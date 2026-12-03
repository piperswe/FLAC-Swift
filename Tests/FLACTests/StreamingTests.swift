import FLACToolSupport
import Foundation
import XCTest

@testable import FLAC

final class StreamingTests: XCTestCase {
  enum Failure: Error { case injected }
  func testArbitrarySplitsAndOrderedWorkers() throws {
    var rng: UInt64 = 12345
    func random() -> UInt32 {
      rng = rng &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      return UInt32(truncatingIfNeeded: rng >> 32)
    }
    let f = try PCMFormat(sampleRate: 48000, channels: 2, bitsPerSample: 32)
    var pcm = (0..<12002).map { _ in Int32(bitPattern: random()) }
    pcm.replaceSubrange(0..<4, with: [.min, .max, .max, .min])
    for container in [FLACContainer.native, .ogg(serialNumber: 123)] {
      var config = try EncoderOptions(level: 8)
      config.blockSize = 256
      config.verify = true
      let single = try FLACEncoder.encode(pcm, format: f, options: config, container: container)
      config.threads = 4
      XCTAssertEqual(
        try FLACEncoder.encode(pcm, format: f, options: config, container: container), single)
      var multiple: [UInt8] = []
      var output: [Int32] = []
      let encoder = try FLACEncoder(
        format: f, options: config, container: container, write: { multiple += $0 },
        rewriteHeader: { multiple.replaceSubrange(0..<$0.count, with: $0) })
      var start = 0
      while start < pcm.count {
        let end = min(start + Int(random() % 803) + 1, pcm.count)
        try encoder.feed(interleaved: Array(pcm[start..<end]))
        start = end
      }
      try encoder.finish()
      XCTAssertEqual(single, multiple)
      let decoder = FLACDecoder { output += $0.samples }
      var position = 0
      while position < single.count {
        let end = min(position + Int(random() % 161) + 1, single.count)
        try decoder.feed(Array(single[position..<end]))
        position = end
      }
      try decoder.finish()
      XCTAssertEqual(output, pcm)
    }
  }

  func testOggLinksWithFormatChanges() throws {
    let a = try PCMFormat(sampleRate: 44100, channels: 1, bitsPerSample: 16)
    let b = try PCMFormat(sampleRate: 96000, channels: 2, bitsPerSample: 24)
    let first = try FLACEncoder.encode([1, -2, 3], format: a, container: .ogg(serialNumber: 1))
    let second = try FLACEncoder.encode([6, 7, 8, 9], format: b, container: .ogg(serialNumber: 2))
    var formats: [PCMFormat] = []
    var lengths: [UInt64] = []
    var samples: [Int32] = []
    let decoder = FLACDecoder(
      onLinkEnd: { lengths.append($0) }, onMetadata: { formats.append($0.streamInfo.format) }
    ) { samples += $0.samples }
    try decoder.feed(first + second)
    try decoder.finish()
    XCTAssertEqual(formats, [a, b])
    XCTAssertEqual(lengths, [3, 2])
    XCTAssertEqual(samples, [1, -2, 3, 6, 7, 8, 9])
    XCTAssertThrowsError(try FLACDecoder.decode(Array((first + second).dropLast())))
  }

  func testFrameRecoveryReportsErrorsAcrossFeedBoundaries() throws {
    let format = try PCMFormat(sampleRate: 44100, channels: 1, bitsPerSample: 8)
    var options = try EncoderOptions(level: 0)
    options.blockSize = 16
    let samples = (0..<95).map(Int32.init)
    var input = try FLACEncoder.encode(samples, format: format, options: options)
    let frames = try FLACDecoder.decode(input)
    let head = try FLACMetadata(input).audioOffset
    input[head + frames[0].encodedByteCount + frames[1].encodedByteCount - 1] ^= 1
    var issues: [FLACDecoder.RecoveryIssue] = []
    var output: [Int32] = []
    var offsets: [UInt64?] = []
    let decoder = FLACDecoder(recoverErrors: true, onRecovery: { issues.append($0) }) {
      offsets.append($0.encodedByteOffset)
      output += $0.samples
    }
    for byte in input { try decoder.feed([byte]) }
    try decoder.finish()
    XCTAssertEqual(issues, [.frameChecksum, .lostSync])
    var expectedOffsets = frames.map(\.encodedByteOffset)
    expectedOffsets[1] = nil
    XCTAssertEqual(offsets, expectedOffsets)
    XCTAssertEqual(output, Array(samples[..<16]) + Array(repeating: 0, count: 16) + Array(samples[32...]))

    let abort = FLACDecoder(recoverErrors: true, onRecovery: { _ in throw Failure.injected }) { _ in }
    XCTAssertThrowsError(try abort.feed(input)) { XCTAssertTrue($0 is Failure) }
    XCTAssertThrowsError(try abort.finish())
  }

  func testHeaderlessFixedFramesReportReleaseSampleNumbers() throws {
    let format = try PCMFormat(sampleRate: 44100, channels: 1, bitsPerSample: 16)
    var options = try EncoderOptions(level: 0)
    options.blockSize = 16
    let input = (0..<35).map(Int32.init)
    let bytes = try FLACEncoder.encode(input, format: format, options: options)
    let frames = try FLACDecoder.decode(bytes)
    XCTAssertEqual(frames.map(\.firstSampleNumber), [0, 16, 32])
    let offset = try FLACMetadata(bytes).audioOffset + XCTUnwrap(frames.first).encodedByteCount
    let tail = try FLACDecoder.decode(Array(bytes.dropFirst(offset)))
    XCTAssertEqual(tail.map(\.firstSampleNumber), [16, 6])
    XCTAssertEqual(tail.flatMap(\.samples), Array(input.dropFirst(16)))
  }

  func testRecoveryFindsSplitSyncAfterRepeatedFFBytes() throws {
    let format = try PCMFormat(sampleRate: 44100, channels: 1, bitsPerSample: 16)
    let samples: [Int32] = [1, -2, 3]
    let bytes = try FLACEncoder.encode(samples, format: format)
    let audio = try FLACMetadata(bytes).audioOffset
    var issues: [FLACDecoder.RecoveryIssue] = []
    var frames: [PCMFrame] = []
    let decoder = FLACDecoder(recoverErrors: true, onRecovery: { issues.append($0) }) {
      frames.append($0)
    }
    try decoder.feed(Array(bytes[..<audio]))
    let garbage = Array(repeating: UInt8(0xff), count: 65536)
    try decoder.feed(garbage)
    try decoder.feed([0xfa, bytes[audio]])
    try decoder.feed(Array(bytes[(audio + 1)...]))
    try decoder.feed([0xff])
    try decoder.finish()
    XCTAssertEqual(issues, [.lostSync, .lostSync])
    XCTAssertEqual(frames.flatMap(\.samples), samples)
    XCTAssertEqual(frames.first?.encodedByteOffset, UInt64(audio + garbage.count + 1))
  }

  func testLeadingID3TagAcrossChunkBoundariesAndMetadataEdits() throws {
    let format = try PCMFormat(sampleRate: 44100, channels: 1, bitsPerSample: 16)
    let pcm: [Int32] = [100, -200, 300, -400]
    let original = try FLACEncoder.encode(pcm, format: format, metadata: [.padding(128)])
    let tag: [UInt8] = [73, 68, 51, 4, 0, 0, 0, 0, 1, 3] + Array(repeating: 0, count: 131)
    let encoded = tag + original
    var decoded: [Int32] = []
    var offset: Int?
    let decoder = FLACDecoder(onMetadata: { offset = $0.audioOffset }) { decoded += $0.samples }
    for byte in encoded { try decoder.feed([byte]) }
    try decoder.finish()
    XCTAssertEqual(decoded, pcm)
    XCTAssertEqual(offset, try FLACMetadata(original).audioOffset + tag.count)
    var corrupt = encoded
    corrupt[tag.count + 26] ^= 1
    XCTAssertThrowsError(try FLACDecoder.decode(corrupt))
    var badLength = encoded
    badLength[9] |= 128
    XCTAssertThrowsError(try FLACMetadata(badLength))
    XCTAssertThrowsError(try FLACDecoder.decode(Array(tag.dropLast())))

    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let copy = file.appendingPathExtension("copy")
    defer { for url in [file, copy] { try? FileManager.default.removeItem(at: url) } }
    try Data(encoded).write(to: file)
    let iterator = try FLACMetadataIterator(file: file)
    XCTAssertEqual(try iterator.blockOffset(), tag.count + 4)
    XCTAssertTrue(iterator.next())
    XCTAssertEqual(try iterator.blockOffset(), tag.count + 42)
    for destination in [nil, copy] {
      try FLACMetadata.edit(input: file, output: destination) {
        $0.blocks.insert(.application(id: 7, data: [2, 3]), at: 0)
        if destination == nil { try $0.adjustPadding() }
      }
      let url = destination ?? file
      let edited = try Data(contentsOf: url)
      let header = try FLACMetadata(file: url)
      XCTAssertEqual(edited.prefix(tag.count), Data(tag))
      if destination == nil { XCTAssertEqual(header.audioOffset, offset) }
      XCTAssertEqual(edited.dropFirst(header.audioOffset), Data(encoded.dropFirst(try XCTUnwrap(offset))))
      XCTAssertEqual(try FLACReader(file: url).read(from: 1, count: 2), [-200, 300])
    }
  }

  func testCallbackAndIntegrityFailures() throws {
    let f = try PCMFormat(sampleRate: 8000, channels: 2, bitsPerSample: 8)
    var encoded = try FLACEncoder.encode([1, 2, 3, 4], format: f)
    let decoder = FLACDecoder { _ in throw Failure.injected }
    XCTAssertThrowsError(try decoder.feed(encoded)) { XCTAssertTrue($0 is Failure) }
    XCTAssertThrowsError(try decoder.finish())
    encoded[26] ^= 1
    XCTAssertThrowsError(try FLACDecoder.decode(encoded)) {
      XCTAssertEqual($0 as? FLACError, .checksum("STREAMINFO MD5"))
    }
    encoded[26] ^= 1
    encoded[encoded.count - 1] ^= 1
    XCTAssertThrowsError(try FLACDecoder.decode(encoded))
    var calls = 0
    let encoder = try FLACEncoder(
      format: f,
      write: { _ in
        calls += 1
        if calls == 2 { throw Failure.injected }
      })
    try encoder.feed(planar: [[1, 3], [2, 4]])
    XCTAssertThrowsError(try encoder.finish()) { XCTAssertTrue($0 is Failure) }
    let incomplete = try FLACEncoder(format: f, write: { _ in })
    try incomplete.feed(interleaved: [1])
    XCTAssertThrowsError(try incomplete.finish())
  }

  func testMetadataAndAudioPreservation() throws {
    let f = try PCMFormat(sampleRate: 44100, channels: 1, bitsPerSample: 16)
    let pic = Picture(
      type: 3, mimeType: "image/jpeg", description: "Cover", width: 4, height: 4, depth: 24,
      colors: 0, data: [1, 2, 3])
    let cue = CueSheet(tracks: [
      .init(offset: 0, number: 1, indices: [.init(offset: 0, number: 1)]),
      .init(offset: 16, number: 170),
    ])
    let blocks: [MetadataBlock] = [
      .application(id: 0x1234_5678, data: [2]), .picture(pic), .cueSheet(cue),
      .unknown(type: 93, data: [0, 197, 255]), .padding(64),
    ]
    let initial = try FLACEncoder.encode([1, -3, 9], format: f, metadata: blocks)
    let before = try FLACMetadata(initial)
    XCTAssertEqual(Array(before.blocks.dropFirst()), blocks)
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let source = dir.appendingPathComponent("in.flac")
    let other = dir.appendingPathComponent("out.flac")
    try Data(initial).write(to: source)
    try FLACMetadata.edit(input: source, output: other) {
      $0.blocks.insert(.application(id: 0, data: [1, 2, 3]), at: 0)
    }
    XCTAssertEqual(try Data(contentsOf: source), Data(initial))
    let after = Array(try Data(contentsOf: other))
    let header = try FLACMetadata(after)
    XCTAssertEqual(initial[before.audioOffset...], after[header.audioOffset...])
  }

  func testSeekTableFinalization() throws {
    var o = try EncoderOptions(level: 0)
    o.blockSize = 128
    let f = try PCMFormat(sampleRate: 22050, channels: 1, bitsPerSample: 16)
    let pcm = (0..<1050).map(Int32.init)
    let points = [0, 1, 160, 1024, 5000].map {
      SeekPoint(sample: UInt64($0), offset: 0, samples: 0)
    }
    let bytes = try FLACEncoder.encode(pcm, format: f, options: o, metadata: [.seekTable(points)])
    let file = try FLACReader(bytes)
    guard case .seekTable(let table) = file.metadata.blocks.last else {
      return XCTFail("missing SEEKTABLE")
    }
    XCTAssertEqual(table.map(\.sample), [0, 128, 1024, .max, .max])
    for sample in [0, 6, 127, 128, 987, 1024, 1049, 1050] {
      XCTAssertEqual(
        try file.read(from: UInt64(sample), count: 40), Array(pcm.dropFirst(sample).prefix(40)))
    }
  }
}
