// Swift port of the object API and ownership tests in src/test_libFLAC/metadata_object.c.
// See COPYING.GPL.
import CFLAC
import Foundation
import XCTest

final class MetadataObjectTests: XCTestCase {
  typealias Block = UnsafeMutablePointer<FLAC__StreamMetadata>

  func assertClone(_ source: Block, file: StaticString = #filePath, line: UInt = #line) throws {
    let copy = try XCTUnwrap(FLAC__metadata_object_clone(source), file: file, line: line)
    defer { FLAC__metadata_object_delete(copy) }
    XCTAssertNotEqual(copy, source, file: file, line: line)
    XCTAssertNotEqual(FLAC__metadata_object_is_equal(source, copy), 0, file: file, line: line)
    copy.pointee.is_last = source.pointee.is_last == 0 ? 1 : 0
    XCTAssertEqual(FLAC__metadata_object_is_equal(source, copy), 0, file: file, line: line)
  }

  // Allocate with the C allocator for the API's copy == false ownership mode.
  func owned(_ bytes: [UInt8]) throws -> UnsafeMutablePointer<UInt8> {
    let buffer = try XCTUnwrap(malloc(bytes.count + 1)).assumingMemoryBound(to: UInt8.self)
    for (i, byte) in bytes.enumerated() { buffer[i] = byte }
    buffer[bytes.count] = 0
    return buffer
  }

  func testStreamInfoPaddingAndApplication() throws {
    for (kind, size) in [
      (FLAC__METADATA_TYPE_STREAMINFO, 34), (FLAC__METADATA_TYPE_PADDING, 0),
      (FLAC__METADATA_TYPE_APPLICATION, 4),
    ] {
      let block = try XCTUnwrap(FLAC__metadata_object_new(kind))
      defer { FLAC__metadata_object_delete(block) }
      XCTAssertEqual(block.pointee.length, UInt32(size))
      try assertClone(block)
      guard kind == FLAC__METADATA_TYPE_APPLICATION else { continue }
      for copy: Int32 in [1, 0] {
        let bytes = Array("abcd".utf8)
        let input = try owned(bytes)
        let ok = FLAC__metadata_object_application_set_data(block, input, 4, copy)
        if copy == 1 || ok == 0 { free(input) }
        XCTAssertNotEqual(ok, 0)
        XCTAssertEqual(block.pointee.length, 8)
        XCTAssertEqual(
          Array(UnsafeBufferPointer(start: block.pointee.data.application.data, count: 4)), bytes)
        try assertClone(block)
      }
    }
  }

  func testSeekTable() throws {
    let block = try XCTUnwrap(FLAC__metadata_object_new(FLAC__METADATA_TYPE_SEEKTABLE))
    defer { FLAC__metadata_object_delete(block) }
    func check(_ expected: [UInt64], line: UInt = #line) {
      let table = block.pointee.data.seek_table
      XCTAssertEqual(block.pointee.length, UInt32(expected.count * 18), line: line)
      XCTAssertEqual(table.num_points, UInt32(expected.count), line: line)
      guard Int(table.num_points) == expected.count else { return }
      XCTAssertEqual(table.points == nil, expected.isEmpty, line: line)
      for (i, sample) in expected.enumerated() {
        XCTAssertEqual(table.points[i].sample_number, sample, line: line)
        XCTAssertEqual(table.points[i].frame_samples, 0, line: line)
        XCTAssertEqual(table.points[i].stream_offset, 0, line: line)
      }
    }
    check([])
    try assertClone(block)
    for size in [2, 1, 0] {
      XCTAssertNotEqual(FLAC__metadata_object_seektable_resize_points(block, UInt32(size)), 0)
      check(Array(repeating: .max, count: size))
      XCTAssertNotEqual(FLAC__metadata_object_seektable_is_legal(block), 0)
    }
    var samples: [UInt64] = []
    for (index, sample): (Int, UInt64) in [(0, .max), (0, 1), (1, 2), (3, 3)] {
      let p = FLAC__StreamMetadata_SeekPoint(
        sample_number: sample, stream_offset: 0, frame_samples: 0)
      XCTAssertNotEqual(FLAC__metadata_object_seektable_insert_point(block, UInt32(index), p), 0)
      samples.insert(sample, at: index)
      check(samples)
    }
    try assertClone(block)
    for index in [2, 2, 0] {
      XCTAssertNotEqual(FLAC__metadata_object_seektable_delete_point(block, UInt32(index)), 0)
      samples.remove(at: index)
      check(samples)
    }
    FLAC__metadata_object_seektable_set_point(
      block, 0, .init(sample_number: 1, stream_offset: 0, frame_samples: 0))
    check([1])
    XCTAssertNotEqual(FLAC__metadata_object_seektable_resize_points(block, 0), 0)
    XCTAssertNotEqual(FLAC__metadata_object_seektable_template_append_placeholders(block, 2), 0)
    check([.max, .max])
    XCTAssertNotEqual(FLAC__metadata_object_seektable_template_append_point(block, 7), 0)
    check([.max, .max, 7])
    var appended: [UInt64] = [3, 7]
    XCTAssertNotEqual(
      FLAC__metadata_object_seektable_template_append_points(block, &appended, 2), 0)
    check([.max, .max, 7, 3, 7])
    XCTAssertNotEqual(
      FLAC__metadata_object_seektable_template_append_spaced_points(block, 3, 30), 0)
    check([.max, .max, 7, 3, 7, 0, 10, 20])
    samples = [0, 3, 7, 10, 20, .max, .max]
    for compact: Int32 in [1, 0] {
      XCTAssertNotEqual(FLAC__metadata_object_seektable_template_sort(block, compact), 0)
      XCTAssertNotEqual(FLAC__metadata_object_seektable_is_legal(block), 0)
      check(samples)
    }
    for distance: UInt32 in [10, 11] {
      XCTAssertNotEqual(
        FLAC__metadata_object_seektable_template_append_spaced_points_by_samples(
          block, distance, 30), 0)
      samples += [0, UInt64(distance), UInt64(distance * 2)]
      check(samples)
    }
  }

  func testPicture() throws {
    let block = try XCTUnwrap(FLAC__metadata_object_new(FLAC__METADATA_TYPE_PICTURE))
    defer { FLAC__metadata_object_delete(block) }
    XCTAssertEqual(block.pointee.length, 32)
    try assertClone(block)
    for copy: Int32 in [1, 0] {
      for (mime, legal) in [("image/png\t", false), ("image/png", true)] {
        let text = try XCTUnwrap(strdup(mime))
        let ok = FLAC__metadata_object_picture_set_mime_type(block, text, copy)
        if copy == 1 || ok == 0 { free(text) }
        XCTAssertNotEqual(ok, 0)
        XCTAssertEqual(String(cString: block.pointee.data.picture.mime_type), mime)
        XCTAssertEqual(FLAC__metadata_object_picture_is_legal(block, nil) != 0, legal)
      }
      for invalid in [true, false] {
        let bytes = Array("DESCRIPTION".utf8) + (invalid ? [255] : [])
        let text = try owned(bytes)
        let ok = FLAC__metadata_object_picture_set_description(block, text, copy)
        if copy == 1 || ok == 0 { free(text) }
        XCTAssertNotEqual(ok, 0)
        XCTAssertEqual(
          Array(
            UnsafeBufferPointer(start: block.pointee.data.picture.description, count: bytes.count)),
          bytes)
        XCTAssertEqual(FLAC__metadata_object_picture_is_legal(block, nil) != 0, !invalid)
      }
      let bytes = Array("PNGDATA".utf8)
      let input = try owned(bytes)
      let ok = FLAC__metadata_object_picture_set_data(block, input, UInt32(bytes.count), copy)
      if copy == 1 || ok == 0 { free(input) }
      XCTAssertNotEqual(ok, 0)
      XCTAssertEqual(block.pointee.length, 32 + 9 + 11 + 7)
      XCTAssertEqual(
        Array(
          UnsafeBufferPointer(
            start: block.pointee.data.picture.data,
            count: Int(block.pointee.data.picture.data_length))), bytes)
      try assertClone(block)
    }
  }
}

extension MetadataObjectTests {
  func testVorbisCommentPairs() throws {
    var entry = FLAC__StreamMetadata_VorbisComment_Entry()
    XCTAssertNotEqual(
      FLAC__metadata_object_vorbiscomment_entry_from_name_value_pair(&entry, "name", "value"), 0)
    defer { free(entry.entry) }
    XCTAssertEqual(String(cString: entry.entry), "name=value")
    var name: UnsafeMutablePointer<CChar>?
    var value: UnsafeMutablePointer<CChar>?
    XCTAssertNotEqual(
      FLAC__metadata_object_vorbiscomment_entry_to_name_value_pair(entry, &name, &value), 0)
    defer {
      free(name)
      free(value)
    }
    XCTAssertEqual(String(cString: try XCTUnwrap(name)), "name")
    XCTAssertEqual(String(cString: try XCTUnwrap(value)), "value")
    XCTAssertNotEqual(FLAC__metadata_object_vorbiscomment_entry_matches(entry, "name", 4), 0)
    XCTAssertEqual(FLAC__metadata_object_vorbiscomment_entry_matches(entry, "blah", 4), 0)
  }

  func testVorbisCommentMutations() throws {
    for copy: Int32 in [1, 0] {
      let block = try XCTUnwrap(FLAC__metadata_object_new(FLAC__METADATA_TYPE_VORBIS_COMMENT))
      defer { FLAC__metadata_object_delete(block) }
      var vendor = String(cString: block.pointee.data.vorbis_comment.vendor_string.entry)
      var fields = [String]()
      func check(line: UInt = #line) {
        let comment = block.pointee.data.vorbis_comment
        XCTAssertEqual(comment.num_comments, UInt32(fields.count), line: line)
        XCTAssertEqual(String(cString: comment.vendor_string.entry), vendor, line: line)
        XCTAssertEqual(
          block.pointee.length,
          UInt32(8 + vendor.utf8.count + fields.reduce(0) { $0 + 4 + $1.utf8.count }), line: line)
        guard comment.num_comments == fields.count else { return }
        for (i, field) in fields.enumerated() {
          XCTAssertEqual(comment.comments[i].length, UInt32(field.utf8.count), line: line)
          XCTAssertEqual(String(cString: comment.comments[i].entry), field, line: line)
        }
      }
      func apply(
        _ text: String, _ f: (FLAC__StreamMetadata_VorbisComment_Entry) -> Int32, line: UInt = #line
      ) throws {
        let entry = FLAC__StreamMetadata_VorbisComment_Entry(
          length: UInt32(text.utf8.count), entry: try owned(Array(text.utf8)))
        let ok = f(entry)
        if copy == 1 || ok == 0 { free(entry.entry) }
        XCTAssertNotEqual(ok, 0, line: line)
      }
      func append(_ value: String) throws {
        try apply(value) { FLAC__metadata_object_vorbiscomment_append_comment(block, $0, copy) }
        fields.append(value)
        check()
      }
      try assertClone(block)
      for n in [2, 1, 0] {
        XCTAssertNotEqual(FLAC__metadata_object_vorbiscomment_resize_comments(block, UInt32(n)), 0)
        fields = Array(repeating: "", count: n)
        check()
      }
      try append("name1=field1")
      try append("name2=field2")
      XCTAssertNotEqual(FLAC__metadata_object_vorbiscomment_resize_comments(block, 0), 0)
      fields = []
      for (index, value) in [
        (0, "name1=field1"), (0, "name2=field2"), (1, "name3=field3"), (3, "name4=field4"),
        (4, "name3=field3dup1"), (5, "name3=field3dup1"),
      ] {
        try apply(value) {
          FLAC__metadata_object_vorbiscomment_insert_comment(block, UInt32(index), $0, copy)
        }
        fields.insert(value, at: index)
        check()
      }
      for (name, start, found): (String, UInt32, Int32) in [
        ("name3", 0, 1), ("name3", 2, 4), ("name3", 5, 5),
        ("name2", 0, 0), ("name2", 1, -1), ("blah", 0, -1),
      ] {
        XCTAssertEqual(
          FLAC__metadata_object_vorbiscomment_find_entry_from(block, start, name), found)
      }
      for all: Int32 in [0, 1] {
        let text = all == 0 ? "name3=field3new1" : "name3=field3new2"
        try apply(text) {
          FLAC__metadata_object_vorbiscomment_replace_comment(block, $0, all, copy)
        }
        fields[1] = text
        if all != 0 { fields.removeLast(2) }
        check()
      }
      try assertClone(block)
      for i in [2, 2, 0] {
        XCTAssertNotEqual(FLAC__metadata_object_vorbiscomment_delete_comment(block, UInt32(i)), 0)
        fields.remove(at: i)
        check()
      }
      for n in 0..<3 { try append("rem0=val" + String(n)) }
      XCTAssertEqual(FLAC__metadata_object_vorbiscomment_remove_entry_matching(block, "blah"), 0)
      XCTAssertEqual(FLAC__metadata_object_vorbiscomment_remove_entry_matching(block, "rem0"), 1)
      fields.remove(at: 1)
      check()
      XCTAssertEqual(FLAC__metadata_object_vorbiscomment_remove_entries_matching(block, "blah"), 0)
      XCTAssertEqual(FLAC__metadata_object_vorbiscomment_remove_entries_matching(block, "rem0"), 2)
      fields.removeLast(2)
      check()
      fields[0] = "name5=field5"
      try apply(fields[0]) { FLAC__metadata_object_vorbiscomment_set_comment(block, 0, $0, copy) }
      vendor = "name6=field6"
      try apply(vendor) { FLAC__metadata_object_vorbiscomment_set_vendor_string(block, $0, copy) }
      check()
    }
  }
}

extension MetadataObjectTests {
  func testCueSheetTracksAndIndices() throws {
    let empty = try XCTUnwrap(FLAC__metadata_object_cuesheet_track_new())
    let duplicate = try XCTUnwrap(FLAC__metadata_object_cuesheet_track_clone(empty))
    XCTAssertEqual(duplicate.pointee.num_indices, 0)
    XCTAssertNil(duplicate.pointee.indices)
    FLAC__metadata_object_cuesheet_track_delete(duplicate)
    FLAC__metadata_object_cuesheet_track_delete(empty)
    for copy: Int32 in [1, 0] {
      let block = try XCTUnwrap(FLAC__metadata_object_new(FLAC__METADATA_TYPE_CUESHEET))
      defer { FLAC__metadata_object_delete(block) }
      var numbers: [UInt8] = []
      var indices: [UInt8] = []
      func check(line: UInt = #line) {
        let sheet = block.pointee.data.cue_sheet
        XCTAssertEqual(sheet.num_tracks, UInt32(numbers.count), line: line)
        XCTAssertEqual(
          block.pointee.length, UInt32(396 + 36 * numbers.count + 12 * indices.count), line: line)
        guard sheet.num_tracks == numbers.count else { return }
        for (i, n) in numbers.enumerated() {
          let track = sheet.tracks[i]
          XCTAssertEqual(track.number, n, line: line)
          XCTAssertEqual(track.offset, n == 0 ? 0 : UInt64(n - 1) * 10, line: line)
          if n != 0 {
            let isrc = withUnsafeBytes(of: track.isrc) {
              String(decoding: $0.prefix(12), as: UTF8.self)
            }
            XCTAssertEqual(isrc, String(UnicodeScalar(64 + n)) + "BCDE1234567", line: line)
          }
          let expected = i == 0 ? indices : []
          XCTAssertEqual(Int(track.num_indices), expected.count, line: line)
          guard track.num_indices == expected.count else { continue }
          for (j, number) in expected.enumerated() {
            XCTAssertEqual(track.indices[j].number, number, line: line)
            XCTAssertEqual(
              track.indices[j].offset, number == 0 ? 0 : UInt64(number - 1) * 10, line: line)
          }
        }
      }
      func track(_ n: UInt8) -> FLAC__StreamMetadata_CueSheet_Track {
        var t = FLAC__StreamMetadata_CueSheet_Track()
        t.offset = UInt64(n - 1) * 10
        t.number = n
        let isrc = String(UnicodeScalar(64 + n)) + "BCDE1234567"
        withUnsafeMutableBytes(of: &t.isrc) { $0.copyBytes(from: isrc.utf8) }
        return t
      }
      check()
      try assertClone(block)
      for size in [2, 1, 0] {
        XCTAssertNotEqual(FLAC__metadata_object_cuesheet_resize_tracks(block, UInt32(size)), 0)
        numbers = Array(repeating: 0, count: size)
        check()
      }
      let base: UInt8 = copy != 0 ? 1 : 7
      for (delta, i) in [0, 0, 1, 3].enumerated() {
        let n = base + UInt8(delta)
        var t = track(n)
        XCTAssertNotEqual(
          FLAC__metadata_object_cuesheet_insert_track(block, UInt32(i), &t, copy), 0)
        numbers.insert(n, at: i)
        check()
      }
      if copy != 0 {
        XCTAssertNotEqual(FLAC__metadata_object_cuesheet_insert_blank_track(block, 4), 0)
        numbers.append(0)
        check()
      }
      try assertClone(block)
      for i in (copy != 0 ? [4, 2, 2, 0] : [2, 2, 0]) {
        XCTAssertNotEqual(FLAC__metadata_object_cuesheet_delete_track(block, UInt32(i)), 0)
        numbers.remove(at: i)
        check()
      }
      var last = track(base + 4)
      XCTAssertNotEqual(FLAC__metadata_object_cuesheet_set_track(block, 0, &last, copy), 0)
      numbers = [base + 4]
      check()
      var violation: UnsafePointer<CChar>?
      XCTAssertEqual(FLAC__metadata_object_cuesheet_is_legal(block, 1, &violation), 0)
      XCTAssertNotNil(violation)
      for size in [2, 1, 0] {
        XCTAssertNotEqual(
          FLAC__metadata_object_cuesheet_track_resize_indices(block, 0, UInt32(size)), 0)
        indices = Array(repeating: 0, count: size)
        check()
      }
      for (delta, i) in [0, 0, 1, 3].enumerated() {
        let index = FLAC__StreamMetadata_CueSheet_Index(
          offset: UInt64(delta) * 10, number: UInt8(delta + 1))
        XCTAssertNotEqual(
          FLAC__metadata_object_cuesheet_track_insert_index(block, 0, UInt32(i), index), 0)
        indices.insert(index.number, at: i)
        check()
      }
      XCTAssertNotEqual(FLAC__metadata_object_cuesheet_track_insert_blank_index(block, 0, 4), 0)
      indices.append(0)
      check()
      try assertClone(block)
      for i in [4, 2, 2, 0] {
        XCTAssertNotEqual(FLAC__metadata_object_cuesheet_track_delete_index(block, 0, UInt32(i)), 0)
        indices.remove(at: i)
        check()
      }
    }
  }
}
