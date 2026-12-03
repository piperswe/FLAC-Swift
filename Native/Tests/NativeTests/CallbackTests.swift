// Swift translations of the public stream and seekable-stream encoder and decoder tests.
import CFLAC
import Foundation
import XCTest

private final class MemoryFile {
  var bytes: [UInt8] = []
  var offset = 0
  var samples: [Int32] = []
  var finalSamples: UInt64?
  var lastFrameCRC: UInt16?
  var encodedFrameNumbers: [UInt32] = []
  var encodedFrameLengths: [UInt32] = []
  var frameTypes: [UInt32] = []
  var errors: [UInt32] = []
  var metadata: [UInt32] = []
  var encoderReadCalls = 0
  var stopWriting = false
  static func get(_ p: UnsafeMutableRawPointer?) -> MemoryFile {
    Unmanaged<MemoryFile>.fromOpaque(p!).takeUnretainedValue()
  }
}

final class CallbackTests: XCTestCase {
  func testEncoderInitStatusesAndReuse() throws {
    let encoder = try XCTUnwrap(FLAC__stream_encoder_new())
    defer { FLAC__stream_encoder_delete(encoder) }
    func start() -> FLAC__StreamEncoderInitStatus {
      FLAC__stream_encoder_init_stream(
        encoder, { _, _, _, _, _, _ in FLAC__STREAM_ENCODER_WRITE_STATUS_OK },
        nil, nil, nil, nil)
    }
    XCTAssertEqual(FLAC__stream_encoder_get_blocksize(encoder), 0)
    XCTAssertNotEqual(FLAC__stream_encoder_set_blocksize(encoder, 16), 0)
    XCTAssertNotEqual(FLAC__stream_encoder_set_limit_min_bitrate(encoder, 1), 0)
    XCTAssertNotEqual(FLAC__stream_encoder_set_compression_level(encoder, UInt32.max), 0)
    XCTAssertEqual(FLAC__stream_encoder_get_limit_min_bitrate(encoder), 1)
    XCTAssertEqual(FLAC__stream_encoder_get_blocksize(encoder), 16)
    XCTAssertNotEqual(FLAC__stream_encoder_set_max_lpc_order(encoder, 33), 0)
    XCTAssertEqual(start(), FLAC__STREAM_ENCODER_INIT_STATUS_INVALID_MAX_LPC_ORDER)
    XCTAssertNotEqual(FLAC__stream_encoder_set_max_lpc_order(encoder, 17), 0)
    XCTAssertEqual(start(), FLAC__STREAM_ENCODER_INIT_STATUS_BLOCK_SIZE_TOO_SMALL_FOR_LPC_ORDER)
    XCTAssertNotEqual(FLAC__stream_encoder_set_max_lpc_order(encoder, 13), 0)
    XCTAssertNotEqual(FLAC__stream_encoder_set_qlp_coeff_precision(encoder, 2), 0)
    XCTAssertEqual(start(), FLAC__STREAM_ENCODER_INIT_STATUS_INVALID_QLP_COEFF_PRECISION)
    XCTAssertNotEqual(FLAC__stream_encoder_set_qlp_coeff_precision(encoder, 0), 0)
    XCTAssertEqual(start(), FLAC__STREAM_ENCODER_INIT_STATUS_NOT_STREAMABLE)
    XCTAssertNotEqual(FLAC__stream_encoder_set_streamable_subset(encoder, 0), 0)
    XCTAssertEqual(start(), FLAC__STREAM_ENCODER_INIT_STATUS_OK)
    XCTAssertEqual(FLAC__stream_encoder_set_blocksize(encoder, 64), 0)
    XCTAssertEqual(FLAC__stream_encoder_finish(encoder), 1)
    XCTAssertEqual(FLAC__stream_encoder_get_blocksize(encoder), 0)
    XCTAssertEqual(FLAC__stream_encoder_get_limit_min_bitrate(encoder), 0)
    XCTAssertEqual(FLAC__stream_encoder_get_streamable_subset(encoder), 1)
    XCTAssertNotEqual(FLAC__stream_encoder_set_max_lpc_order(encoder, 0), 0)
    XCTAssertEqual(start(), FLAC__STREAM_ENCODER_INIT_STATUS_OK)
    XCTAssertEqual(FLAC__stream_encoder_get_blocksize(encoder), 1152)
    XCTAssertEqual(FLAC__stream_encoder_finish(encoder), 1)
  }

  func testPublicStreamLayers() throws {
    let count = 1237
    let original = (0..<count).map { Int32(($0 % 53) * 4) }
    for ogg in [false, true] {
      for seekable in [false, true] {
        let file = MemoryFile()
        let context = Unmanaged.passUnretained(file).toOpaque()
        let encoder = try XCTUnwrap(FLAC__stream_encoder_new())
        defer { FLAC__stream_encoder_delete(encoder) }
        XCTAssertNotEqual(FLAC__stream_encoder_set_channels(encoder, 1), 0)
        XCTAssertNotEqual(FLAC__stream_encoder_set_bits_per_sample(encoder, 16), 0)
        XCTAssertNotEqual(FLAC__stream_encoder_set_sample_rate(encoder, 44100), 0)
        XCTAssertNotEqual(
          FLAC__stream_encoder_set_total_samples_estimate(encoder, UInt64(count)), 0)
        XCTAssertNotEqual(FLAC__stream_encoder_set_verify(encoder, 1), 0)
        XCTAssertNotEqual(FLAC__stream_encoder_set_blocksize(encoder, 576), 0)
        let write: FLAC__StreamEncoderWriteCallback = { _, data, length, samples, frame, context in
          let file = MemoryFile.get(context)
          guard !file.stopWriting, let data else {
            return FLAC__STREAM_ENCODER_WRITE_STATUS_FATAL_ERROR
          }
          if samples > 0 {
            file.encodedFrameNumbers.append(frame)
            file.encodedFrameLengths.append(samples)
          }
          file.bytes.replaceSubrange(
            file.offset..<min(file.offset + length, file.bytes.count),
            with: UnsafeBufferPointer(start: data, count: length))
          file.offset += length
          return FLAC__STREAM_ENCODER_WRITE_STATUS_OK
        }
        let seek: FLAC__StreamEncoderSeekCallback = { _, offset, context in
          let file = MemoryFile.get(context)
          guard offset <= file.bytes.count else { return FLAC__STREAM_ENCODER_SEEK_STATUS_ERROR }
          file.offset = Int(offset)
          return FLAC__STREAM_ENCODER_SEEK_STATUS_OK
        }
        let tell: FLAC__StreamEncoderTellCallback = { _, out, context in
          out?.pointee = UInt64(MemoryFile.get(context).offset)
          return FLAC__STREAM_ENCODER_TELL_STATUS_OK
        }
        let info: FLAC__StreamEncoderMetadataCallback = { _, metadata, context in
          MemoryFile.get(context).finalSamples = metadata?.pointee.data.stream_info.total_samples
        }
        let read: FLAC__StreamEncoderReadCallback = { _, dest, size, context in
          let file = MemoryFile.get(context)
          guard let size, let dest else { return FLAC__STREAM_ENCODER_READ_STATUS_ABORT }
          file.encoderReadCalls += 1
          let n = min(7, size.pointee, file.bytes.count - file.offset)
          for i in 0..<n { dest[i] = file.bytes[file.offset + i] }
          file.offset += n
          size.pointee = n
          return n == 0
            ? FLAC__STREAM_ENCODER_READ_STATUS_END_OF_STREAM
            : FLAC__STREAM_ENCODER_READ_STATUS_CONTINUE
        }
        let status =
          ogg
          ? FLAC__stream_encoder_init_ogg_stream(
            encoder, seekable ? read : nil, write, seekable ? seek : nil, seekable ? tell : nil,
            info, context)
          : FLAC__stream_encoder_init_stream(
            encoder, write, seekable ? seek : nil, seekable ? tell : nil, info, context)
        XCTAssertEqual(status, FLAC__STREAM_ENCODER_INIT_STATUS_OK)
        XCTAssertNotEqual(
          FLAC__stream_encoder_process_interleaved(encoder, original, UInt32(count)), 0)
        XCTAssertNotEqual(FLAC__stream_encoder_finish(encoder), 0)
        XCTAssertEqual(file.finalSamples, UInt64(count))
        XCTAssertEqual(file.encoderReadCalls > 0, ogg && seekable)
        XCTAssertEqual(file.encodedFrameLengths.reduce(0, +), UInt32(count))
        if ogg {
          XCTAssertEqual(file.encodedFrameNumbers.last, 2)
        } else {
          XCTAssertEqual(file.encodedFrameNumbers, [0, 1, 2])
          XCTAssertEqual(file.encodedFrameLengths, [576, 576, 85])
        }
        file.offset = 0

        let decoder = try XCTUnwrap(FLAC__stream_decoder_new())
        defer { FLAC__stream_decoder_delete(decoder) }
        XCTAssertNotEqual(FLAC__stream_decoder_set_md5_checking(decoder, 1), 0)
        XCTAssertNotEqual(FLAC__stream_decoder_set_metadata_respond_all(decoder), 0)
        let source: FLAC__StreamDecoderReadCallback = { _, dest, size, context in
          let file = MemoryFile.get(context)
          guard let size, let dest else { return FLAC__STREAM_DECODER_READ_STATUS_ABORT }
          let n = min(size.pointee, 127, file.bytes.count - file.offset)
          for i in 0..<n { dest[i] = file.bytes[file.offset + i] }
          file.offset += n
          size.pointee = n
          return n == 0
            ? FLAC__STREAM_DECODER_READ_STATUS_END_OF_STREAM
            : FLAC__STREAM_DECODER_READ_STATUS_CONTINUE
        }
        let sink: FLAC__StreamDecoderWriteCallback = { _, frame, planes, context in
          guard let frame, let plane = planes?[0] else {
            return FLAC__STREAM_DECODER_WRITE_STATUS_ABORT
          }
          let file = MemoryFile.get(context)
          file.samples += UnsafeBufferPointer(
            start: plane, count: Int(frame.pointee.header.blocksize))
          file.frameTypes.append(frame.pointee.subframes.0.type.rawValue)
          file.lastFrameCRC = frame.pointee.footer.crc
          return FLAC__STREAM_DECODER_WRITE_STATUS_CONTINUE
        }
        let meta: FLAC__StreamDecoderMetadataCallback = { _, meta, context in
          if let meta { MemoryFile.get(context).metadata.append(meta.pointee.type.rawValue) }
        }
        let error: FLAC__StreamDecoderErrorCallback = { _, status, context in
          MemoryFile.get(context).errors.append(status.rawValue)
        }
        let result =
          ogg
          ? FLAC__stream_decoder_init_ogg_stream(
            decoder, source, nil, nil, nil, nil, sink, meta, error, context)
          : FLAC__stream_decoder_init_stream(
            decoder, source, nil, nil, nil, nil, sink, meta, error, context)
        XCTAssertEqual(result, FLAC__STREAM_DECODER_INIT_STATUS_OK)
        XCTAssertNotEqual(FLAC__stream_decoder_process_until_end_of_stream(decoder), 0)
        XCTAssertNotEqual(FLAC__stream_decoder_finish(decoder), 0)
        XCTAssertEqual(file.errors, [])
        XCTAssertEqual(file.metadata, [0, 4])
        XCTAssertEqual(file.samples, original)
        XCTAssertTrue(file.frameTypes.contains(where: { $0 != 0 }))
        XCTAssertNotNil(file.lastFrameCRC)
      }
    }
  }
}
