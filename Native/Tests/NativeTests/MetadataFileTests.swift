// FLAC 1.5.0 src/test_libFLAC/metadata_manip.c, levels zero and one.
import CFLAC
import Foundation
import ReleaseFixtures
import XCTest

final class MetadataFileTests: XCTestCase {
  private func checkInfo(_ info: FLAC__StreamMetadata_StreamInfo) {
    XCTAssertEqual(info.channels, 1)
    XCTAssertEqual(info.bits_per_sample, 8)
    XCTAssertEqual(info.sample_rate, 44100)
    XCTAssertEqual(info.min_blocksize, 576)
    XCTAssertEqual(info.max_blocksize, 576)
  }

  func testID3PrefixedFileAtAllMetadataLevels() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let tag = Data([73, 68, 51, 3, 0, 0, 0, 0, 0, 3, 0, 0, 0])
    let original = tag + (try Data(contentsOf: ReleaseFixtures.file("metadata-plain.flac")))
    try original.write(to: file)
    var info = FLAC__StreamMetadata()
    XCTAssertEqual(FLAC__metadata_get_streaminfo(file.path, &info), 1)
    checkInfo(info.data.stream_info)
    let iter = try XCTUnwrap(FLAC__metadata_simple_iterator_new())
    defer { FLAC__metadata_simple_iterator_delete(iter) }
    XCTAssertEqual(FLAC__metadata_simple_iterator_init(iter, file.path, 1, 0), 1)
    XCTAssertEqual(FLAC__metadata_simple_iterator_get_block_offset(iter), Int64(tag.count + 4))
    let chain = try XCTUnwrap(FLAC__metadata_chain_new())
    defer { FLAC__metadata_chain_delete(chain) }
    XCTAssertEqual(FLAC__metadata_chain_read(chain, file.path), 1)
    XCTAssertEqual(FLAC__metadata_chain_check_if_tempfile_needed(chain, 1), 0)
    XCTAssertEqual(FLAC__metadata_chain_write(chain, 1, 0), 1)
    XCTAssertEqual(try Data(contentsOf: file), original)
  }

  func testReleaseFileGetters() throws {
    for name in ["metadata-extra.flac", "metadata-extra.oga"] {
      let path = try ReleaseFixtures.file(name).path
      var info = FLAC__StreamMetadata()
      XCTAssertEqual(FLAC__metadata_get_streaminfo(path, &info), 1)
      checkInfo(info.data.stream_info)
      var block: UnsafeMutablePointer<FLAC__StreamMetadata>?
      XCTAssertEqual(FLAC__metadata_get_tags(path, &block), 1)
      XCTAssertEqual(try XCTUnwrap(block).pointee.data.vorbis_comment.num_comments, 0)
      FLAC__metadata_object_delete(block)
      block = nil
      XCTAssertEqual(FLAC__metadata_get_cuesheet(path, &block), 1)
      XCTAssertEqual(try XCTUnwrap(block).pointee.data.cue_sheet.lead_in, 123)
      FLAC__metadata_object_delete(block)
      if name.hasSuffix(".flac") {
        block = nil
        XCTAssertEqual(
          FLAC__metadata_get_picture(
            path, &block, .init(rawValue: .max), nil, nil,
            .max, .max, .max, .max), 1)
        XCTAssertEqual(
          try XCTUnwrap(block).pointee.data.picture.type,
          FLAC__STREAM_METADATA_PICTURE_TYPE_FRONT_COVER)
        FLAC__metadata_object_delete(block)
      }
    }
  }

  func testReleaseReadOnlyIterator() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.copyItem(at: ReleaseFixtures.file("metadata-plain.flac"), to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: file.path)
    let it = try XCTUnwrap(FLAC__metadata_simple_iterator_new())
    defer { FLAC__metadata_simple_iterator_delete(it) }
    let forceReadOnly: Int32 = FileManager.default.isWritableFile(atPath: file.path) ? 1 : 0
    XCTAssertEqual(FLAC__metadata_simple_iterator_init(it, file.path, forceReadOnly, 0), 1)
    XCTAssertEqual(FLAC__metadata_simple_iterator_is_writable(it), 0)
    let stream = try XCTUnwrap(FLAC__metadata_simple_iterator_get_block(it))
    defer { FLAC__metadata_object_delete(stream) }
    XCTAssertEqual(stream.pointee.type, FLAC__METADATA_TYPE_STREAMINFO)
    XCTAssertEqual(stream.pointee.length, 34)
    XCTAssertEqual(stream.pointee.is_last, 0)
    checkInfo(stream.pointee.data.stream_info)
    XCTAssertEqual(FLAC__metadata_simple_iterator_next(it), 1)
    XCTAssertEqual(FLAC__metadata_simple_iterator_next(it), 1)
    let padding = try XCTUnwrap(FLAC__metadata_simple_iterator_get_block(it))
    defer { FLAC__metadata_object_delete(padding) }
    XCTAssertEqual(padding.pointee.type, FLAC__METADATA_TYPE_PADDING)
    XCTAssertEqual(padding.pointee.length, 1234)
    XCTAssertEqual(padding.pointee.is_last, 1)
    XCTAssertEqual(FLAC__metadata_simple_iterator_next(it), 0)
    XCTAssertEqual(FLAC__metadata_simple_iterator_prev(it), 1)
    XCTAssertEqual(FLAC__metadata_simple_iterator_prev(it), 1)
    XCTAssertEqual(FLAC__metadata_simple_iterator_prev(it), 0)
    XCTAssertEqual(FLAC__metadata_simple_iterator_set_block(it, stream, 0), 0)
    XCTAssertEqual(
      FLAC__metadata_simple_iterator_status(it), FLAC__METADATA_SIMPLE_ITERATOR_STATUS_NOT_WRITABLE)
  }
}
