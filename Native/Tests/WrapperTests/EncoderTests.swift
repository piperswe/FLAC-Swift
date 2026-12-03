// Four public encoder layers in FLAC 1.5.0 src/test_libFLAC++/encoders.cpp.
import CFLAC
import FLACXX
import Foundation
import ReleaseFixtures
import WrapperInspection
import XCTest

#if canImport(Darwin)
  import Darwin
#else
  import Glibc
#endif

final class WrapperEncoderTests: XCTestCase {

  func testReleaseEncoderLayers() throws {
    let samples = (0..<1024).map { Int32($0 & 7) }
    let metadata = try ReleaseFixtures.blocks("encoder-blocks.bin").map { bytes in
      var raw = bytes
      return try XCTUnwrap(FLAC__metadata_object_set_raw(&raw, UInt32(raw.count)))
    }
    defer { metadata.forEach { FLAC__metadata_object_delete($0) } }
    for ogg in [false, true] {
      for layer: TestIOLayer in [.stream, .seekable, .file, .filename] {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: path) }
        let handle = layer == .filename ? nil : try XCTUnwrap(fopen(path.path, "w+b"))
        let encoder = try XCTUnwrap(makeTestEncoder(layer, handle))
        defer { deleteTestEncoder(encoder) }
        let view = TestEncoderView(stream: encoder)
        XCTAssertTrue(view.is_valid())
        if ogg { XCTAssertTrue(view.set_ogg_serial_number(12345)) }
        XCTAssertTrue(view.set_verify(true))
        XCTAssertTrue(view.set_streamable_subset(true))
        XCTAssertTrue(view.set_channels(1))
        XCTAssertTrue(view.set_bits_per_sample(8))
        XCTAssertTrue(view.set_sample_rate(44100))
        XCTAssertTrue(view.set_compression_level(UInt32.max))
        XCTAssertTrue(view.set_blocksize(576))
        XCTAssertTrue(view.set_do_mid_side_stereo(false))
        XCTAssertTrue(view.set_loose_mid_side_stereo(false))
        XCTAssertTrue(view.set_max_lpc_order(0))
        XCTAssertTrue(view.set_qlp_coeff_precision(0))
        XCTAssertTrue(view.set_do_qlp_coeff_prec_search(false))
        XCTAssertTrue(view.set_do_escape_coding(false))
        XCTAssertTrue(view.set_do_exhaustive_model_search(false))
        XCTAssertTrue(view.set_min_residual_partition_order(0))
        XCTAssertTrue(view.set_max_residual_partition_order(0))
        XCTAssertTrue(view.set_rice_parameter_search_dist(0))
        XCTAssertTrue(view.set_total_samples_estimate(0))
        XCTAssertTrue(view.set_limit_min_bitrate(true))
        var pointers = metadata.map(Optional.some)
        XCTAssertTrue(view.set_metadata(&pointers, UInt32(metadata.count)))
        let status = openTestEncoder(encoder, layer, ogg, handle, path.path)
        XCTAssertEqual(status, FLAC__STREAM_ENCODER_INIT_STATUS_OK)
        XCTAssertEqual(view.get_state(), FLAC__STREAM_ENCODER_OK)
        _ = view.get_verify_decoder_state()
        var absolute: UInt64 = 0
        var frame: UInt32 = 0
        var channel: UInt32 = 0
        var sample: UInt32 = 0
        var expected: Int32 = 0
        var actual: Int32 = 0
        view.get_verify_decoder_error_stats(
          &absolute, &frame, &channel, &sample, &expected, &actual)
        XCTAssertEqual(view.get_verify(), true)
        XCTAssertEqual(view.get_streamable_subset(), true)
        XCTAssertEqual(view.get_channels(), 1)
        XCTAssertEqual(view.get_bits_per_sample(), 8)
        XCTAssertEqual(view.get_sample_rate(), 44100)
        XCTAssertEqual(view.get_blocksize(), 576)
        XCTAssertEqual(view.get_do_mid_side_stereo(), false)
        XCTAssertEqual(view.get_loose_mid_side_stereo(), false)
        XCTAssertEqual(view.get_max_lpc_order(), 0)
        _ = view.get_qlp_coeff_precision()
        XCTAssertEqual(view.get_do_qlp_coeff_prec_search(), false)
        XCTAssertEqual(view.get_do_escape_coding(), false)
        XCTAssertEqual(view.get_do_exhaustive_model_search(), false)
        XCTAssertEqual(view.get_min_residual_partition_order(), 0)
        XCTAssertEqual(view.get_max_residual_partition_order(), 0)
        XCTAssertEqual(view.get_rice_parameter_search_dist(), 0)
        XCTAssertEqual(view.get_total_samples_estimate(), 0)
        XCTAssertEqual(view.get_limit_min_bitrate(), true)
        let planarOK = samples.withUnsafeBufferPointer { buffer in
          var plane = buffer.baseAddress
          return view.process(&plane, UInt32(samples.count))
        }
        XCTAssertTrue(planarOK)
        XCTAssertEqual(
          view.process_interleaved(samples, UInt32(samples.count)), true)
        XCTAssertTrue(view.finish())
        if let handle, layer != .file { XCTAssertEqual(fclose(handle), 0) }
        XCTAssertGreaterThan(try Data(contentsOf: path).count, 42)
      }
    }
  }
}
