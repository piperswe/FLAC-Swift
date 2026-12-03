import FLAC
import FLACToolSupport
// Port of the tiny, small, seek-table, unknown-length and chained seeking cases.
import Foundation
import XCTest

final class SeekTests: XCTestCase {
  private func multiplex(_ flac: [UInt8], with name: String) throws -> [UInt8] {
    let folder = try XCTUnwrap(Bundle.module.resourceURL).appendingPathComponent("Fixtures/seeking")
    let other = Array(try Data(contentsOf: folder.appendingPathComponent(name)))
    func pages(_ bytes: [UInt8]) throws -> [ArraySlice<UInt8>] {
      var result: [ArraySlice<UInt8>] = []
      var start = 0
      while start < bytes.count {
        guard bytes.count - start >= 27, bytes[start..<start + 4].elementsEqual("OggS".utf8)
        else { throw FLACError.invalid("Ogg page header") }
        let segments = start + 27
        let body = segments + Int(bytes[start + 26])
        guard body <= bytes.count else { throw FLACError.truncated }
        let end = body + bytes[segments..<body].reduce(0) { $0 + Int($1) }
        guard end <= bytes.count else { throw FLACError.truncated }
        result.append(bytes[start..<end])
        start = end
      }
      return result
    }
    let side = try pages(other)
    let audio = try pages(flac)
    // All BOS pages precede the secondary headers and audio of every logical stream.
    let bos = side.prefix { $0[$0.startIndex + 5] & 2 != 0 }
    var output = Array(bos.joined())
    output += try XCTUnwrap(audio.first)
    output += side.dropFirst(bos.count).dropLast().joined()
    output += audio.dropFirst().prefix(1).joined()
    output += try XCTUnwrap(side.last)
    output += audio.dropFirst(2).joined()
    return output
  }

  func testPositionedReadsAcrossContinuedFrames() throws {
    let format = try PCMFormat(sampleRate: 96000, channels: 2, bitsPerSample: 32)
    var options = try EncoderOptions(level: 0)
    options.blockSize = 16384
    var state: UInt64 = 7
    let samples = (0..<(5 * options.blockSize * 2 + 6)).map { _ -> Int32 in
      state = state &* 6_364_136_223_846_793_005 &+ 1
      return Int32(truncatingIfNeeded: state >> 32)
    }
    let target = 3 * options.blockSize
    let points = [SeekPoint(sample: UInt64(target), offset: 0, samples: 0)]
    for container in [FLACContainer.native, .ogg(serialNumber: 17)] {
      let bytes = try FLACEncoder.encode(
        samples, format: format, options: options,
        container: container, metadata: [.seekTable(points)])
      var high: UInt64 = 0
      var low = UInt64.max
      var fail = false
      let reader = try FLACReader(length: UInt64(bytes.count)) { offset, requested in
        if fail { throw CocoaError(.fileReadUnknown) }
        let at = Int(offset)
        let n = min(requested, 1 + at % 131)
        high = max(high, offset + UInt64(n))
        low = min(low, offset)
        return Array(bytes[at..<(at + n)])
      }
      if container == .native { XCTAssertEqual(high, UInt64(reader.metadata.audioOffset)) }
      low = .max
      XCTAssertEqual(
        try reader.read(from: UInt64(target), count: 19),
        Array(samples[target * 2..<(target + 19) * 2]))
      XCTAssertGreaterThan(low, UInt64(reader.metadata.audioOffset))
      fail = true
      XCTAssertThrowsError(try reader.read(from: UInt64(target), count: 1)) {
        XCTAssertEqual(($0 as NSError).code, CocoaError.fileReadUnknown.rawValue)
      }
      fail = false
      XCTAssertEqual(
        try reader.read(from: UInt64(samples.count / 2 - 2), count: 4), Array(samples.suffix(4)))
      let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: file) }
      try Data(bytes).write(to: file)
      XCTAssertEqual(
        try FLACReader(file: file).read(from: UInt64(target), count: 19),
        Array(samples[target * 2..<(target + 19) * 2]))
    }
    XCTAssertThrowsError(try FLACReader(length: 4) { _, _ in [] })
    XCTAssertThrowsError(try FLACReader(length: 4) { _, _ in Array(repeating: 0, count: 5) })
  }

  func testReleaseSeekMatrix() throws {
    let extended = Int(ProcessInfo.processInfo.environment["FLAC_SWIFT_TEST_LEVEL"] ?? "") ?? -1
    var state: UInt64 = 4321
    func random() -> UInt64 {
      state = state &* 6_364_136_223_846_793_005 &+ 1
      return state >> 16
    }
    for channels in [1, 2] {
      let depth = channels == 1 ? 8 : 16
      let format = try PCMFormat(sampleRate: 44100, channels: channels, bitsPerSample: depth)
      let count = channels == 1 ? 32 : extended >= 0 ? 393216 : 4359
      let pcm = (0..<count * channels).map { _ in
        Int32(truncatingIfNeeded: random()) >> (32 - depth)
      }
      var options = try EncoderOptions()
      options.blockSize = 576
      let iterations = channels == 2 && extended > 1 ? 10000 : 100
      func check(_ reader: FLACReader, samples: [Int32]) throws {
        let length = samples.count / channels
        for i in 0..<iterations {
          let start = i < 10 ? i : i < 20 ? length - (i - 10) : Int(random() % UInt64(length))
          let n = min(73, length - start)
          XCTAssertEqual(
            try reader.read(from: UInt64(start), count: 73),
            Array(samples[start * channels..<(start + n) * channels]))
        }
      }
      for withTable in [false, true] {
        let blocks: [MetadataBlock] =
          withTable
          ? [try .seekTable(seekTemplate(["10x"], samples: count, sampleRate: 44100))] : []
        let native = try FLACEncoder.encode(pcm, format: format, options: options, metadata: blocks)
        try check(FLACReader(native), samples: pcm)
        var header = try FLACMetadata(native)
        header.streamInfo.totalSamples = 0
        try check(FLACReader(header.encoded() + native.dropFirst(header.audioOffset)), samples: pcm)
      }
      let first = try FLACEncoder.encode(
        pcm, format: format, options: options, container: .ogg(serialNumber: 11))
      try check(FLACReader(first), samples: pcm)
      let tail = Array(pcm.suffix(min(187500, count / 2) * channels))
      let second = try FLACEncoder.encode(
        tail, format: format, options: options, container: .ogg(serialNumber: 12))
      let chained = try FLACReader(first + second)
      XCTAssertEqual(chained.linkMetadata.count, 2)
      try check(chained, samples: pcm + tail)
      if channels == 2 {
        let multiplexed =
          try multiplex(second, with: "mux-800.ogg") + multiplex(first, with: "mux-900.ogg")
        let reader = try FLACReader(multiplexed)
        XCTAssertEqual(reader.linkMetadata.count, 2)
        try check(reader, samples: tail + pcm)
        XCTAssertEqual(
          try reader.read(from: UInt64(tail.count / channels - 2), count: 5),
          Array(tail.suffix(2 * channels) + pcm.prefix(3 * channels)))
      }
      XCTAssertEqual(
        try chained.read(from: UInt64(count - 2), count: 5),
        Array(pcm.suffix(2 * channels) + tail.prefix(3 * channels)))
    }
  }
}
