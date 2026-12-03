// Four public encoder layers in FLAC 1.5.0 src/test_libFLAC/encoders.c.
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

final class ReleaseEncoderTests: XCTestCase {
  private enum Layer: CaseIterable { case stream, seekable, file, filename }

  func testReleaseEncoderLayers() throws {
    let samples = (0..<1024).map { Int32($0 & 7) }
    let metadata = try ReleaseFixtures.blocks("encoder-blocks.bin").map { bytes in
      var raw = bytes
      return try XCTUnwrap(FLAC__metadata_object_set_raw(&raw, UInt32(raw.count)))
    }
    defer { metadata.forEach { FLAC__metadata_object_delete($0) } }
    for ogg in [false, true] {
      for layer in Layer.allCases {
        let encoder = try XCTUnwrap(FLAC__stream_encoder_new())
        defer { FLAC__stream_encoder_delete(encoder) }
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: path) }
        if ogg { XCTAssertEqual(FLAC__stream_encoder_set_ogg_serial_number(encoder, 12345), 1) }
        XCTAssertEqual(FLAC__stream_encoder_set_verify(encoder, 1), 1)
        XCTAssertEqual(FLAC__stream_encoder_set_streamable_subset(encoder, 1), 1)
        XCTAssertEqual(FLAC__stream_encoder_set_channels(encoder, 1), 1)
        XCTAssertEqual(FLAC__stream_encoder_set_bits_per_sample(encoder, 8), 1)
        XCTAssertEqual(FLAC__stream_encoder_set_sample_rate(encoder, 44100), 1)
        XCTAssertEqual(FLAC__stream_encoder_set_compression_level(encoder, UInt32.max), 1)
        XCTAssertEqual(FLAC__stream_encoder_set_blocksize(encoder, 576), 1)
        XCTAssertEqual(FLAC__stream_encoder_set_do_mid_side_stereo(encoder, 0), 1)
        XCTAssertEqual(FLAC__stream_encoder_set_loose_mid_side_stereo(encoder, 0), 1)
        XCTAssertEqual(FLAC__stream_encoder_set_max_lpc_order(encoder, 0), 1)
        XCTAssertEqual(FLAC__stream_encoder_set_qlp_coeff_precision(encoder, 0), 1)
        XCTAssertEqual(FLAC__stream_encoder_set_do_qlp_coeff_prec_search(encoder, 0), 1)
        XCTAssertEqual(FLAC__stream_encoder_set_do_escape_coding(encoder, 0), 1)
        XCTAssertEqual(FLAC__stream_encoder_set_do_exhaustive_model_search(encoder, 0), 1)
        XCTAssertEqual(FLAC__stream_encoder_set_min_residual_partition_order(encoder, 0), 1)
        XCTAssertEqual(FLAC__stream_encoder_set_max_residual_partition_order(encoder, 0), 1)
        XCTAssertEqual(FLAC__stream_encoder_set_rice_parameter_search_dist(encoder, 0), 1)
        XCTAssertEqual(FLAC__stream_encoder_set_total_samples_estimate(encoder, 0), 1)
        XCTAssertEqual(FLAC__stream_encoder_set_limit_min_bitrate(encoder, 1), 1)
        var pointers = metadata.map(Optional.some)
        XCTAssertEqual(
          FLAC__stream_encoder_set_metadata(encoder, &pointers, UInt32(metadata.count)), 1)
        let handle = layer == .filename ? nil : try XCTUnwrap(fopen(path.path, "w+b"))
        let context = handle.map(UnsafeMutableRawPointer.init)
        let read: FLAC__StreamEncoderReadCallback = { _, bytes, count, io in
          guard let bytes, let count, let io else { return FLAC__STREAM_ENCODER_READ_STATUS_ABORT }
          let file = io.assumingMemoryBound(to: FILE.self)
          count.pointee = fread(bytes, 1, count.pointee, file)
          if ferror(file) != 0 { return FLAC__STREAM_ENCODER_READ_STATUS_ABORT }
          return count.pointee == 0
            ? FLAC__STREAM_ENCODER_READ_STATUS_END_OF_STREAM
            : FLAC__STREAM_ENCODER_READ_STATUS_CONTINUE
        }
        let write: FLAC__StreamEncoderWriteCallback = { _, bytes, count, _, _, io in
          fwrite(bytes, 1, count, io!.assumingMemoryBound(to: FILE.self)) == count
            ? FLAC__STREAM_ENCODER_WRITE_STATUS_OK : FLAC__STREAM_ENCODER_WRITE_STATUS_FATAL_ERROR
        }
        let seek: FLAC__StreamEncoderSeekCallback = { _, offset, io in
          fseeko(io!.assumingMemoryBound(to: FILE.self), off_t(offset), SEEK_SET) == 0
            ? FLAC__STREAM_ENCODER_SEEK_STATUS_OK : FLAC__STREAM_ENCODER_SEEK_STATUS_ERROR
        }
        let tell: FLAC__StreamEncoderTellCallback = { _, out, io in
          let offset = ftello(io!.assumingMemoryBound(to: FILE.self))
          guard offset >= 0 else { return FLAC__STREAM_ENCODER_TELL_STATUS_ERROR }
          out?.pointee = UInt64(offset)
          return FLAC__STREAM_ENCODER_TELL_STATUS_OK
        }
        let status: FLAC__StreamEncoderInitStatus
        switch layer {
        case .stream, .seekable:
          let seekable = layer == .seekable
          let final: FLAC__StreamEncoderMetadataCallback? = seekable ? nil : { _, _, _ in }
          status =
            ogg
            ? FLAC__stream_encoder_init_ogg_stream(
              encoder, seekable ? read : nil, write,
              seekable ? seek : nil, seekable ? tell : nil, final, context)
            : FLAC__stream_encoder_init_stream(
              encoder, write, seekable ? seek : nil, seekable ? tell : nil, final, context)
        case .file:
          status =
            ogg
            ? FLAC__stream_encoder_init_ogg_FILE(encoder, handle, { _, _, _, _, _, _ in }, nil)
            : FLAC__stream_encoder_init_FILE(encoder, handle, { _, _, _, _, _, _ in }, nil)
        case .filename:
          status =
            ogg
            ? FLAC__stream_encoder_init_ogg_file(encoder, path.path, { _, _, _, _, _, _ in }, nil)
            : FLAC__stream_encoder_init_file(encoder, path.path, { _, _, _, _, _, _ in }, nil)
        }
        XCTAssertEqual(status, FLAC__STREAM_ENCODER_INIT_STATUS_OK)
        XCTAssertEqual(FLAC__stream_encoder_get_state(encoder), FLAC__STREAM_ENCODER_OK)
        _ = FLAC__stream_encoder_get_verify_decoder_state(encoder)
        var absolute: UInt64 = 0
        var frame: UInt32 = 0
        var channel: UInt32 = 0
        var sample: UInt32 = 0
        var expected: Int32 = 0
        var actual: Int32 = 0
        FLAC__stream_encoder_get_verify_decoder_error_stats(
          encoder, &absolute, &frame, &channel, &sample, &expected, &actual)
        XCTAssertEqual(FLAC__stream_encoder_get_verify(encoder), 1)
        XCTAssertEqual(FLAC__stream_encoder_get_streamable_subset(encoder), 1)
        XCTAssertEqual(FLAC__stream_encoder_get_channels(encoder), 1)
        XCTAssertEqual(FLAC__stream_encoder_get_bits_per_sample(encoder), 8)
        XCTAssertEqual(FLAC__stream_encoder_get_sample_rate(encoder), 44100)
        XCTAssertEqual(FLAC__stream_encoder_get_blocksize(encoder), 576)
        XCTAssertEqual(FLAC__stream_encoder_get_do_mid_side_stereo(encoder), 0)
        XCTAssertEqual(FLAC__stream_encoder_get_loose_mid_side_stereo(encoder), 0)
        XCTAssertEqual(FLAC__stream_encoder_get_max_lpc_order(encoder), 0)
        _ = FLAC__stream_encoder_get_qlp_coeff_precision(encoder)
        XCTAssertEqual(FLAC__stream_encoder_get_do_qlp_coeff_prec_search(encoder), 0)
        XCTAssertEqual(FLAC__stream_encoder_get_do_escape_coding(encoder), 0)
        XCTAssertEqual(FLAC__stream_encoder_get_do_exhaustive_model_search(encoder), 0)
        XCTAssertEqual(FLAC__stream_encoder_get_min_residual_partition_order(encoder), 0)
        XCTAssertEqual(FLAC__stream_encoder_get_max_residual_partition_order(encoder), 0)
        XCTAssertEqual(FLAC__stream_encoder_get_rice_parameter_search_dist(encoder), 0)
        XCTAssertEqual(FLAC__stream_encoder_get_total_samples_estimate(encoder), 0)
        XCTAssertEqual(FLAC__stream_encoder_get_limit_min_bitrate(encoder), 1)
        let planarOK = samples.withUnsafeBufferPointer { buffer in
          var plane = buffer.baseAddress
          return FLAC__stream_encoder_process(encoder, &plane, UInt32(samples.count))
        }
        XCTAssertEqual(planarOK, 1)
        XCTAssertEqual(
          FLAC__stream_encoder_process_interleaved(encoder, samples, UInt32(samples.count)), 1)
        XCTAssertEqual(FLAC__stream_encoder_finish(encoder), 1)
        if let handle, layer != .file { XCTAssertEqual(fclose(handle), 0) }
        let frames = try FLACDecoder.decode(Array(Data(contentsOf: path)))
        XCTAssertEqual(frames.flatMap(\.samples), samples + samples)
      }
    }
  }
}
