// FLAC 1.5.0 src/test_libFLAC++/decoders.cpp
import CFLAC
import Foundation
import ReleaseFixtures
import WrapperInspection
import XCTest

#if canImport(Darwin)
  import Darwin
#else
  import Glibc
#endif

private final class Observation {
  var blocks: [[UInt8]] = []
  var samples = 0
  var errors: [FLAC__StreamDecoderErrorStatus] = []

  static func get(_ raw: UnsafeMutableRawPointer?) -> Observation {
    Unmanaged<Observation>.fromOpaque(raw!).takeUnretainedValue()
  }
  var callbacks: TestDecoderCallbacks {
    TestDecoderCallbacks(
      context: Unmanaged.passUnretained(self).toOpaque(),
      audio: { raw, count in Observation.get(raw).samples += Int(count) },
      metadata: { raw, block in
        guard let block, let data = FLAC__metadata_object_get_raw(block) else {
          return XCTFail("missing metadata")
        }
        defer { free(data) }
        Observation.get(raw).blocks.append(
          Array(UnsafeBufferPointer(start: data, count: Int(block.pointee.length) + 4)))
      },
      error: { raw, status in Observation.get(raw).errors.append(status) })
  }
}

private final class DecoderLayer {
  let file: URL
  let layer: TestIOLayer
  let observation: Observation
  let view: TestDecoderView
  let callbackFile: UnsafeMutablePointer<FILE>?
  let decoder: OpaquePointer

  init(_ file: URL, _ layer: TestIOLayer) throws {
    self.file = file
    self.layer = layer
    observation = Observation()
    callbackFile =
      layer == .stream || layer == .seekable ? try XCTUnwrap(fopen(file.path, "rb")) : nil
    decoder = try XCTUnwrap(makeTestDecoder(layer, callbackFile, observation.callbacks))
    view = TestDecoderView(stream: decoder)
    XCTAssertTrue(view.is_valid())
  }
  func open() throws {
    if let callbackFile { rewind(callbackFile) }
    let input = layer == .file ? try XCTUnwrap(fopen(file.path, "rb")) : callbackFile
    let status = openTestDecoder(decoder, layer, file.pathExtension == "oga", input, file.path)
    if status != FLAC__STREAM_DECODER_INIT_STATUS_OK, layer == .file, let input { fclose(input) }
    XCTAssertEqual(status, FLAC__STREAM_DECODER_INIT_STATUS_OK)
  }
  deinit {
    deleteTestDecoder(decoder)
    if let callbackFile { fclose(callbackFile) }
  }
}

final class WrapperDecoderTests: XCTestCase {
  private let fixtures = ["reference.flac", "reference.oga", "reference-chained.oga"]
  private let layers: [TestIOLayer] = [.stream, .seekable, .file, .filename]
  private let linkSamples = 524288

  func testReleaseDecoderLayers() throws {
    for name in fixtures {
      let file = try ReleaseFixtures.file(name)
      let chained = name.contains("chained")
      for layer in layers {
        _ = try DecoderLayer(file, layer)
        do { try DecoderLayer(file, layer).open() }

        let test = try DecoderLayer(file, layer)
        let view = test.view
        let observation = test.observation
        if file.pathExtension == "oga" {
          XCTAssertTrue(view.set_ogg_serial_number(chained ? 12346 : 12345))
        }
        XCTAssertTrue(view.set_md5_checking(true))
        if chained { XCTAssertTrue(view.set_decode_chained_stream(true)) }
        try test.open()
        if chained {
          XCTAssertTrue(view.process_until_end_of_link())
          XCTAssertEqual(observation.blocks.count, 1)
          observation.blocks.removeAll()
          XCTAssertEqual(view.get_state(), FLAC__STREAM_DECODER_END_OF_LINK)
          XCTAssertEqual(view.get_link_lengths(nil), -2)
          XCTAssertTrue(view.finish_link())
        } else {
          XCTAssertEqual(view.get_link_lengths(nil), -1)
        }
        XCTAssertTrue(view.get_md5_checking())
        XCTAssertTrue(view.process_until_end_of_metadata())
        XCTAssertEqual(observation.blocks.count, 1)
        observation.samples = 0
        XCTAssertTrue(view.process_single())
        XCTAssertGreaterThan(observation.samples, 0)
        XCTAssertTrue(view.skip_single_frame())
        if test.callbackFile != nil {
          XCTAssertTrue(view.flush())
          XCTAssertTrue(view.process_single())
        }
        let seekable = layer != .stream
        observation.blocks.removeAll()
        XCTAssertEqual(view.seek_absolute(0), seekable)
        if chained {
          XCTAssertEqual(observation.blocks.count, seekable ? 1 : 0)
          observation.blocks.removeAll()
          XCTAssertEqual(view.seek_absolute(UInt64(linkSamples)), seekable)
          XCTAssertEqual(observation.blocks.count, seekable ? 1 : 0)
        }
        XCTAssertTrue(view.process_until_end_of_stream())
        XCTAssertEqual(view.seek_absolute(0), seekable)
        XCTAssertEqual(view.get_link_lengths(nil), chained ? 2 : -1)
        if chained {
          var lengths: UnsafeMutablePointer<UInt64>?
          XCTAssertEqual(view.get_link_lengths(&lengths), 2)
          XCTAssertEqual(
            Array(UnsafeBufferPointer(start: try XCTUnwrap(lengths), count: 2)),
            [UInt64(linkSamples), UInt64(linkSamples)])
          free(lengths)
        }
        XCTAssertEqual(view.get_channels(), 1)
        XCTAssertEqual(view.get_bits_per_sample(), 8)
        XCTAssertEqual(view.get_sample_rate(), 44100)
        XCTAssertGreaterThan(view.get_blocksize(), 0)
        XCTAssertEqual(view.get_channel_assignment(), FLAC__CHANNEL_ASSIGNMENT_INDEPENDENT)
        if let handle = test.callbackFile {
          XCTAssertTrue(view.reset())
          if layer == .stream { rewind(handle) }
          if chained {
            XCTAssertTrue(view.process_until_end_of_link())
            XCTAssertTrue(view.finish_link())
          }
          XCTAssertTrue(view.process_until_end_of_stream())
        }
        XCTAssertTrue(view.finish())
        withExtendedLifetime(test) {}
      }
    }
  }

  func testReleaseMetadataFilters() throws {
    let level = Int(ProcessInfo.processInfo.environment["FLAC_SWIFT_TEST_LEVEL"] ?? "") ?? 0
    for name in fixtures {
      let file = try ReleaseFixtures.file(name)
      let chained = name.contains("chained")
      let main = try chained ? ReleaseFixtures.file("reference.oga") : file
      for (layerIndex, layer) in layers.enumerated() {
        let test = try DecoderLayer(file, layer)
        let view = test.view
        for (index, policy) in ReleaseFixtures.metadataFilters.enumerated() {
          if level < 2 && index % 4 != layerIndex { continue }
          for rule in policy.rules {
            switch rule {
            case .all(let respond):
              XCTAssertTrue(
                respond ? view.set_metadata_respond_all() : view.set_metadata_ignore_all())
            case .type(let type, let respond):
              XCTAssertTrue(
                respond ? view.set_metadata_respond(type) : view.set_metadata_ignore(type))
            case .application(let id, let respond):
              let bytes = Array(id.utf8)
              XCTAssertTrue(
                respond
                  ? view.set_metadata_respond_application(bytes)
                  : view.set_metadata_ignore_application(bytes))
            }
          }
          test.observation.blocks.removeAll()
          test.observation.samples = 0
          XCTAssertTrue(view.set_md5_checking(true))
          if chained { XCTAssertTrue(view.set_decode_chained_stream(true)) }
          try test.open()
          if chained { XCTAssertTrue(view.skip_single_link()) }
          XCTAssertTrue(view.process_until_end_of_stream())
          XCTAssertEqual(
            test.observation.blocks, try ReleaseFixtures.serialized(main, policy.wanted))
          XCTAssertEqual(test.observation.samples, linkSamples)
          XCTAssertEqual(test.observation.errors, [])
          XCTAssertTrue(view.finish())
        }
      }
    }
  }
}

/// The original metadata_manip helper decodes the complete edited file and
/// checks every delivered block against its corresponding in-memory object.
func verifyMetadataFile(_ file: URL, expected: [[UInt8]], line: UInt = #line) throws {
  let test = try DecoderLayer(file, .filename)
  XCTAssertTrue(test.view.set_md5_checking(true), line: line)
  XCTAssertTrue(test.view.set_metadata_respond_all(), line: line)
  try test.open()
  XCTAssertTrue(test.view.process_until_end_of_stream(), line: line)
  XCTAssertEqual(test.observation.blocks, expected, line: line)
  XCTAssertEqual(test.observation.errors, [], line: line)
  XCTAssertEqual(test.observation.samples, 524288, line: line)
  XCTAssertTrue(test.view.finish(), line: line)
}
