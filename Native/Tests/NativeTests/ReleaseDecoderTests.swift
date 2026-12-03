// Four public stream-decoder layers in FLAC 1.5.0 src/test_libFLAC/decoders.c.
import CFLAC
import FLAC
import Foundation
import ReleaseFixtures
import XCTest

#if canImport(Darwin)
  import Darwin
#else
  import Glibc
#endif

private final class DecoderInput {
  let data: [UInt8]
  var position = 0
  var tellStatus = FLAC__STREAM_DECODER_TELL_STATUS_OK
  var lengthStatus = FLAC__STREAM_DECODER_LENGTH_STATUS_OK
  var frameStart: UInt64?
  var blocks: [[UInt8]] = []
  var samples = 0
  var abortReadAt: Int?
  var abortWrite = false
  var errors: [FLAC__StreamDecoderErrorStatus] = []
  init(_ data: [UInt8]) { self.data = data }
  static func get(_ io: UnsafeMutableRawPointer?) -> DecoderInput {
    Unmanaged<DecoderInput>.fromOpaque(io!).takeUnretainedValue()
  }
}

final class ReleaseDecoderTests: XCTestCase {
  private typealias Decoder = UnsafeMutablePointer<FLAC__StreamDecoder>
  private enum Layer: CaseIterable { case stream, seekable, file, filename }
  private let linkSamples = 512 * 1024
  private let fixtures = ["reference.flac", "reference.oga", "reference-chained.oga"]

  func testPositionUsesClientOffsetAndReportsTellErrors() throws {
    let url = try ReleaseFixtures.file("reference.flac")
    let bytes = Array(try Data(contentsOf: url))
    let header = try FLACMetadata(bytes)
    let input = DecoderInput(Array(repeating: 0, count: 17) + bytes)
    input.position = 17
    let decoder = try XCTUnwrap(FLAC__stream_decoder_new())
    defer { FLAC__stream_decoder_delete(decoder) }
    try start(decoder, file: url, layer: .seekable, input: input, chained: false)
    XCTAssertEqual(FLAC__stream_decoder_process_until_end_of_metadata(decoder), 1)
    var offset: UInt64 = 0
    XCTAssertEqual(FLAC__stream_decoder_get_decode_position(decoder, &offset), 1)
    XCTAssertEqual(offset, UInt64(header.audioOffset + 17))
    for status in [FLAC__STREAM_DECODER_TELL_STATUS_ERROR, FLAC__STREAM_DECODER_TELL_STATUS_UNSUPPORTED] {
      input.tellStatus = status
      XCTAssertEqual(FLAC__stream_decoder_get_decode_position(decoder, &offset), 0)
    }
  }

  func testClientAbortsEndProcessingAndPreserveChecksumStatus() throws {
    let url = URL(fileURLWithPath: "signal.flac")
    let format = try PCMFormat(sampleRate: 44100, channels: 1, bitsPerSample: 16)
    let bytes = try FLACEncoder.encode((0..<10000).map { Int32($0 % 257) }, format: format)
    let startOfAudio = try FLACMetadata(bytes).audioOffset
    let first = try XCTUnwrap(FLACDecoder.decode(bytes).first)
    let afterFrame = startOfAudio + first.encodedByteCount
    for md5: Int32 in [0, 1] {
      for limit: Int? in [0, startOfAudio, startOfAudio + 12, afterFrame, nil] {
        let input = DecoderInput(bytes)
        input.abortReadAt = limit
        input.abortWrite = limit == nil
        let decoder = try XCTUnwrap(FLAC__stream_decoder_new())
        defer { FLAC__stream_decoder_delete(decoder) }
        XCTAssertEqual(FLAC__stream_decoder_set_md5_checking(decoder, md5), 1)
        try start(decoder, file: url, layer: .stream, input: input, chained: false)
        XCTAssertEqual(FLAC__stream_decoder_process_until_end_of_stream(decoder), (limit == startOfAudio || limit == afterFrame) ? 1 : 0)
        XCTAssertEqual(FLAC__stream_decoder_get_state(decoder), FLAC__STREAM_DECODER_ABORTED)
        let samples = input.samples
        XCTAssertEqual(samples > 0, limit == nil || limit == afterFrame)
        XCTAssertEqual(FLAC__stream_decoder_process_single(decoder), 1)
        XCTAssertEqual(FLAC__stream_decoder_process_until_end_of_stream(decoder), 1)
        XCTAssertEqual(input.samples, samples)
        XCTAssertTrue(input.errors.isEmpty)
        XCTAssertEqual(FLAC__stream_decoder_finish(decoder), md5 == 0 ? 1 : 0)
      }
    }
  }

  func testOutOfRangeSeekStateAndFrameSize() throws {
    let file = try ReleaseFixtures.file("reference.flac")
    let original = Array(try Data(contentsOf: file))
    var header = try FLACMetadata(original)
    let frames = try FLACDecoder.decode(original)
    let firstSize = try XCTUnwrap(frames.first).sampleCount
    let count = UInt64(frames.reduce(0) { $0 + $1.sampleCount })
    for known in [true, false] {
      header.streamInfo.totalSamples = known ? count : 0
      let input = DecoderInput(try header.encoded() + original.dropFirst(header.audioOffset))
      let decoder = try XCTUnwrap(FLAC__stream_decoder_new())
      defer { FLAC__stream_decoder_delete(decoder) }
      try start(decoder, file: file, layer: .seekable, input: input, chained: false)
      input.lengthStatus = FLAC__STREAM_DECODER_LENGTH_STATUS_UNSUPPORTED
      XCTAssertEqual(FLAC__stream_decoder_seek_absolute(decoder, 12), 0)
      XCTAssertEqual(input.position, 0)
      input.lengthStatus = FLAC__STREAM_DECODER_LENGTH_STATUS_OK
      XCTAssertEqual(FLAC__stream_decoder_seek_absolute(decoder, 12), 1)
      XCTAssertEqual(input.samples, firstSize - 12)
      XCTAssertEqual(FLAC__stream_decoder_get_blocksize(decoder), UInt32(firstSize))
      XCTAssertEqual(input.frameStart, 12)
      XCTAssertEqual(FLAC__stream_decoder_seek_absolute(decoder, count), 0)
      if known {
        XCTAssertEqual(FLAC__stream_decoder_get_state(decoder), FLAC__STREAM_DECODER_SEARCH_FOR_FRAME_SYNC)
        XCTAssertEqual(FLAC__stream_decoder_process_single(decoder), 1)
        XCTAssertEqual(input.frameStart, UInt64(firstSize))
      } else {
        XCTAssertEqual(FLAC__stream_decoder_get_state(decoder), FLAC__STREAM_DECODER_SEEK_ERROR)
        XCTAssertEqual(FLAC__stream_decoder_process_single(decoder), 0)
        XCTAssertEqual(FLAC__stream_decoder_seek_absolute(decoder, 0), 0)
        XCTAssertEqual(FLAC__stream_decoder_reset(decoder), 1)
        XCTAssertEqual(FLAC__stream_decoder_seek_absolute(decoder, 0), 1)
        XCTAssertEqual(input.frameStart, 0)
      }
    }
  }

  func testOggSeekNotifiesOnlyWhenChangingLinks() throws {
    let file = try ReleaseFixtures.file("reference-chained.oga")
    let input = DecoderInput(Array(try Data(contentsOf: file)))
    let decoder = try XCTUnwrap(FLAC__stream_decoder_new())
    defer { FLAC__stream_decoder_delete(decoder) }
    try start(decoder, file: file, layer: .filename, input: input, chained: true)
    XCTAssertEqual(FLAC__stream_decoder_process_until_end_of_metadata(decoder), 1)
    input.blocks.removeAll()
    for (target, callbacks) in [(1, 0), (911, 0), (linkSamples, 1), (linkSamples + 1, 1), (1, 2)] {
      XCTAssertEqual(FLAC__stream_decoder_seek_absolute(decoder, UInt64(target)), 1)
      XCTAssertEqual(input.blocks.count, callbacks)
    }
    for (target, expected) in [(495000, FLAC__STREAM_DECODER_END_OF_LINK), (524287, FLAC__STREAM_DECODER_END_OF_STREAM)] {
      XCTAssertEqual(FLAC__stream_decoder_reset(decoder), 1)
      XCTAssertEqual(FLAC__stream_decoder_seek_absolute(decoder, UInt64(target)), 1)
      XCTAssertEqual(FLAC__stream_decoder_process_until_end_of_link(decoder), 1)
      XCTAssertEqual(FLAC__stream_decoder_get_state(decoder), expected)
    }
  }

  private func start(
    _ decoder: Decoder, file: URL, layer: Layer, input: DecoderInput, chained: Bool
  ) throws {
    let ogg = file.pathExtension == "oga"
    if chained { XCTAssertEqual(FLAC__stream_decoder_set_decode_chained_stream(decoder, 1), 1) }
    let context = Unmanaged.passUnretained(input).toOpaque()
    let read: FLAC__StreamDecoderReadCallback = { _, buffer, count, io in
      let input = DecoderInput.get(io)
      guard let count, let buffer else { return FLAC__STREAM_DECODER_READ_STATUS_ABORT }
      if let limit = input.abortReadAt, limit <= input.position {
        count.pointee = 0
        return FLAC__STREAM_DECODER_READ_STATUS_ABORT
      }
      let end = min(input.data.count, input.abortReadAt ?? input.data.count)
      let n = min(count.pointee, end - input.position)
      count.pointee = n
      guard n > 0 else { return FLAC__STREAM_DECODER_READ_STATUS_END_OF_STREAM }
      input.data.withUnsafeBufferPointer {
        buffer.update(from: $0.baseAddress! + input.position, count: n)
      }
      input.position += n
      return FLAC__STREAM_DECODER_READ_STATUS_CONTINUE
    }
    let seek: FLAC__StreamDecoderSeekCallback = { _, offset, io in
      let input = DecoderInput.get(io)
      guard offset <= UInt64(input.data.count) else {
        return FLAC__STREAM_DECODER_SEEK_STATUS_ERROR
      }
      input.position = Int(offset)
      return FLAC__STREAM_DECODER_SEEK_STATUS_OK
    }
    let tell: FLAC__StreamDecoderTellCallback = { _, out, io in
      out?.pointee = UInt64(DecoderInput.get(io).position)
      return DecoderInput.get(io).tellStatus
    }
    let length: FLAC__StreamDecoderLengthCallback = { _, out, io in
      out?.pointee = UInt64(DecoderInput.get(io).data.count)
      return DecoderInput.get(io).lengthStatus
    }
    let eof: FLAC__StreamDecoderEofCallback = { _, io in
      let input = DecoderInput.get(io)
      return input.position == input.data.count ? 1 : 0
    }
    let write: FLAC__StreamDecoderWriteCallback = { _, frame, planes, io in
      guard let frame, planes?[0] != nil else { return FLAC__STREAM_DECODER_WRITE_STATUS_ABORT }
      let input = DecoderInput.get(io)
      input.frameStart = frame.pointee.header.number.sample_number
      input.samples += Int(frame.pointee.header.blocksize)
      if input.abortWrite { return FLAC__STREAM_DECODER_WRITE_STATUS_ABORT }
      return FLAC__STREAM_DECODER_WRITE_STATUS_CONTINUE
    }
    let meta: FLAC__StreamDecoderMetadataCallback = { _, block, io in
      guard let block, let bytes = FLAC__metadata_object_get_raw(block) else {
        return XCTFail("missing metadata")
      }
      defer { free(bytes) }
      DecoderInput.get(io).blocks.append(
        Array(UnsafeBufferPointer(start: bytes, count: Int(block.pointee.length) + 4)))
    }
    let error: FLAC__StreamDecoderErrorCallback = { _, status, io in
      DecoderInput.get(io).errors.append(status)
    }
    let status: FLAC__StreamDecoderInitStatus
    switch layer {
    case .stream, .seekable:
      let canSeek = layer == .seekable
      status =
        ogg
        ? FLAC__stream_decoder_init_ogg_stream(
          decoder, read, canSeek ? seek : nil, canSeek ? tell : nil,
          canSeek ? length : nil, canSeek ? eof : nil, write, meta, error, context)
        : FLAC__stream_decoder_init_stream(
          decoder, read, canSeek ? seek : nil, canSeek ? tell : nil,
          canSeek ? length : nil, canSeek ? eof : nil, write, meta, error, context)
    case .file:
      let handle = try XCTUnwrap(fopen(file.path, "rb"))
      status =
        ogg
        ? FLAC__stream_decoder_init_ogg_FILE(decoder, handle, write, meta, error, context)
        : FLAC__stream_decoder_init_FILE(decoder, handle, write, meta, error, context)
    case .filename:
      status =
        ogg
        ? FLAC__stream_decoder_init_ogg_file(decoder, file.path, write, meta, error, context)
        : FLAC__stream_decoder_init_file(decoder, file.path, write, meta, error, context)
    }
    XCTAssertEqual(status, FLAC__STREAM_DECODER_INIT_STATUS_OK)
  }

  func testReleaseMetadataFileDecode() throws {
    for kind in ["plain", "extra"] {
      for ext in ["flac", "oga"] {
        let file = try ReleaseFixtures.file("metadata-" + kind + "." + ext)
        let decoder = try XCTUnwrap(FLAC__stream_decoder_new())
        defer { FLAC__stream_decoder_delete(decoder) }
        XCTAssertEqual(FLAC__stream_decoder_set_md5_checking(decoder, 1), 1)
        XCTAssertEqual(FLAC__stream_decoder_set_metadata_respond_all(decoder), 1)
        let observation = DecoderInput([])
        try start(decoder, file: file, layer: .filename, input: observation, chained: false)
        XCTAssertEqual(FLAC__stream_decoder_process_until_end_of_stream(decoder), 1)
        XCTAssertEqual(
          observation.blocks, try ReleaseFixtures.serialized(file, ["S", "V", "P", "C", "I"]))
        XCTAssertEqual(observation.errors, [])
        XCTAssertEqual(observation.samples, linkSamples)
        XCTAssertEqual(FLAC__stream_decoder_finish(decoder), 1)
      }
    }
  }

  func testMD5FinalizationWithPartialDecode() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let format = try PCMFormat(sampleRate: 44100, channels: 1, bitsPerSample: 8)
    let samples = (0..<9000).map { Int32($0 & 7) }
    try FLACEncoder.encode(samples, format: format, to: file)
    for operation in 0..<8 {
      let decoder = try XCTUnwrap(FLAC__stream_decoder_new())
      defer { FLAC__stream_decoder_delete(decoder) }
      let source = DecoderInput([])
      XCTAssertEqual(FLAC__stream_decoder_set_md5_checking(decoder, 1), 1)
      try start(decoder, file: file, layer: .filename, input: source, chained: false)
      XCTAssertEqual(FLAC__stream_decoder_skip_single_frame(decoder), 0)
      if operation > 0 {
        XCTAssertEqual(FLAC__stream_decoder_process_until_end_of_metadata(decoder), 1)
      }
      if operation >= 2 { XCTAssertEqual(FLAC__stream_decoder_process_single(decoder), 1) }
      if operation == 3 || operation == 4 {
        XCTAssertEqual(FLAC__stream_decoder_skip_single_frame(decoder), 1)
      }
      if operation == 5 { XCTAssertEqual(FLAC__stream_decoder_flush(decoder), 1) }
      if operation == 6 { XCTAssertEqual(FLAC__stream_decoder_seek_absolute(decoder, 2), 1) }
      if operation == 4 || operation == 7 {
        XCTAssertEqual(FLAC__stream_decoder_process_until_end_of_stream(decoder), 1)
      }
      XCTAssertEqual(FLAC__stream_decoder_finish(decoder), operation >= 5 ? 1 : 0)
      XCTAssertEqual(FLAC__stream_decoder_finish(decoder), 1)
      withExtendedLifetime(source) {}
    }
  }

  func testReleaseDecoderLayersAndSeeking() throws {
    for name in fixtures {
      let file = try ReleaseFixtures.file(name)
      let ogg = file.pathExtension == "oga"
      let chained = name.contains("chained")
      let data = Array(try Data(contentsOf: file))
      for layer in Layer.allCases {
        let input = DecoderInput(data)
        let decoder = try XCTUnwrap(FLAC__stream_decoder_new())
        defer { FLAC__stream_decoder_delete(decoder) }
        let canSeek: Int32 = layer == .stream ? 0 : 1
        try start(decoder, file: file, layer: layer, input: input, chained: chained)
        XCTAssertEqual(FLAC__stream_decoder_get_link_lengths(decoder, nil), chained ? -2 : -1)
        XCTAssertEqual(
          FLAC__stream_decoder_find_total_samples(decoder),
          canSeek != 0 ? UInt64(linkSamples * (chained ? 2 : 1)) : 0)
        if chained {
          XCTAssertEqual(FLAC__stream_decoder_get_link_lengths(decoder, nil), canSeek != 0 ? 2 : -2)
        }
        XCTAssertEqual(FLAC__stream_decoder_finish(decoder), 1)
        let invalid: FLAC__StreamDecoderInitStatus
        switch layer {
        case .stream, .seekable:
          invalid =
            ogg
            ? FLAC__stream_decoder_init_ogg_stream(
              decoder, nil, nil, nil, nil, nil, nil, nil, nil, nil)
            : FLAC__stream_decoder_init_stream(decoder, nil, nil, nil, nil, nil, nil, nil, nil, nil)
        case .file:
          let handle = try XCTUnwrap(fopen(file.path, "rb"))
          invalid =
            ogg
            ? FLAC__stream_decoder_init_ogg_FILE(decoder, handle, nil, nil, nil, nil)
            : FLAC__stream_decoder_init_FILE(decoder, handle, nil, nil, nil, nil)
          fclose(handle)
        case .filename:
          invalid =
            ogg
            ? FLAC__stream_decoder_init_ogg_file(decoder, file.path, nil, nil, nil, nil)
            : FLAC__stream_decoder_init_file(decoder, file.path, nil, nil, nil, nil)
        }
        XCTAssertEqual(invalid, FLAC__STREAM_DECODER_INIT_STATUS_INVALID_CALLBACKS)
        if ogg {
          XCTAssertEqual(
            FLAC__stream_decoder_set_ogg_serial_number(decoder, chained ? 12346 : 12345), 1)
        }
        XCTAssertEqual(FLAC__stream_decoder_set_md5_checking(decoder, 1), 1)
        input.position = 0
        try start(decoder, file: file, layer: layer, input: input, chained: chained)
        func reset() {
          XCTAssertEqual(FLAC__stream_decoder_reset(decoder), 1)
          if layer == .stream { input.position = 0 }
          input.blocks.removeAll()
        }
        func skipLinks() {
          XCTAssertEqual(FLAC__stream_decoder_skip_single_link(decoder), 1)
          XCTAssertEqual(FLAC__stream_decoder_skip_single_link(decoder), 1)
          XCTAssertEqual(input.blocks.count, 0)
          XCTAssertEqual(
            FLAC__stream_decoder_get_state(decoder), FLAC__STREAM_DECODER_END_OF_STREAM)
        }
        if chained {
          XCTAssertEqual(FLAC__stream_decoder_process_until_end_of_metadata(decoder), 1)
          XCTAssertEqual(input.blocks.count, 1)
          input.blocks.removeAll()
          skipLinks()
          var lengths: UnsafeMutablePointer<UInt64>?
          XCTAssertEqual(FLAC__stream_decoder_get_link_lengths(decoder, &lengths), 2)
          XCTAssertEqual(
            Array(UnsafeBufferPointer(start: try XCTUnwrap(lengths), count: 2)),
            [UInt64(linkSamples), UInt64(linkSamples)])
          free(lengths)
          reset()
          XCTAssertEqual(FLAC__stream_decoder_process_until_end_of_link(decoder), 1)
          XCTAssertEqual(input.blocks.count, 1)
          XCTAssertEqual(FLAC__stream_decoder_get_state(decoder), FLAC__STREAM_DECODER_END_OF_LINK)
          XCTAssertEqual(FLAC__stream_decoder_finish_link(decoder), 1)
          input.blocks.removeAll()
        }
        XCTAssertEqual(FLAC__stream_decoder_get_md5_checking(decoder), 1)
        XCTAssertEqual(FLAC__stream_decoder_process_until_end_of_metadata(decoder), 1)
        XCTAssertEqual(input.blocks.count, 1)
        input.samples = 0
        XCTAssertEqual(FLAC__stream_decoder_process_single(decoder), 1)
        XCTAssertGreaterThan(input.samples, 0)
        XCTAssertEqual(FLAC__stream_decoder_skip_single_frame(decoder), 1)
        if layer == .stream || layer == .seekable {
          XCTAssertEqual(FLAC__stream_decoder_flush(decoder), 1)
          XCTAssertEqual(FLAC__stream_decoder_process_single(decoder), 1)
        }
        input.blocks.removeAll()
        XCTAssertEqual(FLAC__stream_decoder_seek_absolute(decoder, 0), canSeek)
        if chained {
          XCTAssertEqual(input.blocks.count, Int(canSeek))
          input.blocks.removeAll()
          XCTAssertEqual(FLAC__stream_decoder_seek_absolute(decoder, UInt64(linkSamples)), canSeek)
          XCTAssertEqual(input.blocks.count, Int(canSeek))
        }
        input.samples = 0
        XCTAssertEqual(FLAC__stream_decoder_process_until_end_of_stream(decoder), 1)
        XCTAssertGreaterThan(input.samples, 0)
        XCTAssertEqual(FLAC__stream_decoder_seek_absolute(decoder, 0), canSeek)
        XCTAssertEqual(FLAC__stream_decoder_get_channels(decoder), 1)
        XCTAssertEqual(FLAC__stream_decoder_get_bits_per_sample(decoder), 8)
        XCTAssertEqual(FLAC__stream_decoder_get_sample_rate(decoder), 44100)
        XCTAssertGreaterThan(FLAC__stream_decoder_get_blocksize(decoder), 0)
        XCTAssertEqual(
          FLAC__stream_decoder_get_channel_assignment(decoder), FLAC__CHANNEL_ASSIGNMENT_INDEPENDENT
        )
        reset()
        if chained {
          skipLinks()
          reset()
          XCTAssertEqual(FLAC__stream_decoder_skip_single_link(decoder), 1)
        }
        input.samples = 0
        XCTAssertEqual(FLAC__stream_decoder_process_until_end_of_stream(decoder), 1)
        XCTAssertGreaterThan(input.samples, 0)
        XCTAssertEqual(FLAC__stream_decoder_finish(decoder), 1)
        XCTAssertEqual(FLAC__stream_decoder_get_md5_checking(decoder), 0)
        XCTAssertEqual(FLAC__stream_decoder_get_decode_chained_stream(decoder), 0)
        XCTAssertNil(FLAC__stream_decoder_get_client_data(decoder))
      }
    }
  }

  func testReleaseMetadataFilters() throws {
    let extended = Int(ProcessInfo.processInfo.environment["FLAC_SWIFT_TEST_LEVEL"] ?? "") ?? 0
    for name in fixtures {
      let file = try ReleaseFixtures.file(name)
      let chained = name.contains("chained")
      let data = Array(try Data(contentsOf: file))
      let first = file
      let main = try chained ? ReleaseFixtures.file("reference.oga") : first
      for layer in Layer.allCases {
        let decoder = try XCTUnwrap(FLAC__stream_decoder_new())
        defer { FLAC__stream_decoder_delete(decoder) }
        for (i, test) in ReleaseFixtures.metadataFilters.enumerated() {
          // Run every filter in fast mode and the full layer/format matrix at level 2.
          if extended < 2 && i % 4 != Layer.allCases.firstIndex(of: layer) { continue }
          let input = DecoderInput(data)
          for rule in test.rules { XCTAssertEqual(rule.apply(decoder), 1) }
          XCTAssertEqual(FLAC__stream_decoder_set_md5_checking(decoder, 1), 1)
          try start(decoder, file: file, layer: layer, input: input, chained: chained)
          let expected = try ReleaseFixtures.serialized(main, test.wanted)
          if chained {
            XCTAssertEqual(FLAC__stream_decoder_process_until_end_of_link(decoder), 1)
            XCTAssertEqual(input.blocks, try ReleaseFixtures.serialized(first, test.wanted))
            XCTAssertEqual(FLAC__stream_decoder_finish_link(decoder), 1)
            input.blocks.removeAll()
          }
          XCTAssertEqual(FLAC__stream_decoder_process_until_end_of_stream(decoder), 1)
          XCTAssertEqual(input.blocks, expected, name + " filter " + String(i))
          XCTAssertEqual(input.samples, linkSamples * (chained ? 2 : 1))
          if chained && layer != .stream {
            input.blocks.removeAll()
            XCTAssertEqual(FLAC__stream_decoder_seek_absolute(decoder, 0), 1)
            XCTAssertEqual(input.blocks, try ReleaseFixtures.serialized(first, test.wanted))
            input.blocks.removeAll()
            XCTAssertEqual(FLAC__stream_decoder_seek_absolute(decoder, UInt64(linkSamples)), 1)
            XCTAssertEqual(input.blocks, expected)
          }
          XCTAssertEqual(input.errors, [])
          XCTAssertEqual(FLAC__stream_decoder_finish(decoder), 1)
        }
      }
    }
  }
}

extension ReleaseMetadataRule {
  fileprivate func apply(_ decoder: UnsafeMutablePointer<FLAC__StreamDecoder>) -> Int32 {
    switch self {
    case .all(let respond):
      return respond
        ? FLAC__stream_decoder_set_metadata_respond_all(decoder)
        : FLAC__stream_decoder_set_metadata_ignore_all(decoder)
    case .type(let type, let respond):
      return respond
        ? FLAC__stream_decoder_set_metadata_respond(decoder, type)
        : FLAC__stream_decoder_set_metadata_ignore(decoder, type)
    case .application(let id, let respond):
      let bytes = Array(id.utf8)
      return respond
        ? FLAC__stream_decoder_set_metadata_respond_application(decoder, bytes)
        : FLAC__stream_decoder_set_metadata_ignore_application(decoder, bytes)
    }
  }
}
