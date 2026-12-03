// FLAC 1.5.0 src/test_libFLAC++/metadata_manip.cpp
import CFLAC
import FLACXX
import Foundation
import ReleaseFixtures
import WrapperInspection
import XCTest

final class WrapperMetadataFileTests: XCTestCase {
  func testReleaseFileGetters() throws {
    let path = try ReleaseFixtures.file("metadata-extra.flac").path
    var info = FLAC.Metadata.StreamInfo()
    XCTAssertTrue(FLAC.Metadata.get_streaminfo(path, &info))
    XCTAssertEqual(info.get_channels(), 1)
    XCTAssertEqual(info.get_bits_per_sample(), 8)
    XCTAssertEqual(info.get_sample_rate(), 44100)
    XCTAssertEqual(info.get_min_blocksize(), 576)
    XCTAssertEqual(info.get_max_blocksize(), 576)
    for allocate in [true, false] {
      var tags = FLAC.Metadata.VorbisComment()
      XCTAssertTrue(inspection.readTags(path, &tags, allocate))
      XCTAssertEqual(tags.get_num_comments(), 0)
      var cue = FLAC.Metadata.CueSheet()
      XCTAssertTrue(inspection.readCue(path, &cue, allocate))
      XCTAssertEqual(cue.get_lead_in(), 123)
      var picture = FLAC.Metadata.Picture()
      XCTAssertTrue(inspection.readPicture(path, &picture, allocate))
      XCTAssertEqual(picture.get_type(), FLAC__STREAM_METADATA_PICTURE_TYPE_FRONT_COVER)
    }
  }
}

private enum BlockSpec {
  case padding(UInt32)
  case app(Character, Int)
}
private enum Edit {
  case next, previous, rejectRemove, rejectReplace
  case remove(Bool)
  case rate(UInt32)
  case insert(BlockSpec, Bool)
  case replace(BlockSpec, Bool)
}

extension WrapperMetadataFileTests {
  func testReleaseSimpleIterator() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.copyItem(at: ReleaseFixtures.file("metadata-plain.flac"), to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    let original = try ReleaseFixtures.nativeParts(file)
    try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: file.path)
    let cursor = inspection.SimpleCursor.make()
    defer { cursor.destroy() }
    XCTAssertTrue(cursor.open(file.path, FileManager.default.isWritableFile(atPath: file.path)))
    XCTAssertFalse(cursor.writable())
    func current() throws -> [UInt8] {
      let block = try XCTUnwrap(cursor.copyBlock())
      defer { FLAC__metadata_object_delete(block) }
      let data = try XCTUnwrap(FLAC__metadata_object_get_raw(block))
      defer { free(data) }
      return Array(UnsafeBufferPointer(start: data, count: Int(block.pointee.length) + 4))
    }
    XCTAssertEqual(try current(), original.blocks[0])
    XCTAssertTrue(cursor.next())
    XCTAssertTrue(cursor.next())
    XCTAssertEqual(try current(), original.blocks[2])
    XCTAssertTrue(cursor.last())
    XCTAssertFalse(cursor.next())
    XCTAssertTrue(cursor.prev())
    XCTAssertTrue(cursor.prev())
    XCTAssertFalse(cursor.prev())
    XCTAssertFalse(cursor.setRate(32000))
    try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
    XCTAssertTrue(cursor.open(file.path, false))
    XCTAssertTrue(cursor.writable())
    func change(_ spec: BlockSpec, _ insert: Bool, _ usePadding: Bool) -> Bool {
      switch spec {
      case .padding(let length):
        var block = FLAC.Metadata.Padding()
        block.set_length(length)
        return cursor.change(&block, insert, usePadding)
      case .app(let letter, let count):
        var block = FLAC.Metadata.Application()
        block.set_id([letter.asciiValue!, 117, 104, 0])
        let data = [UInt8](repeating: 0, count: count)
        XCTAssertTrue(block.set_data(data, UInt32(count)))
        return cursor.change(&block, insert, usePadding)
      }
    }
    func step(_ edit: Edit, _ index: Int, _ expected: String, line: UInt = #line) throws {
      switch edit {
      case .next: XCTAssertTrue(cursor.next(), line: line)
      case .previous: XCTAssertTrue(cursor.prev(), line: line)
      case .rejectRemove: XCTAssertFalse(cursor.remove(false), line: line)
      case .rejectReplace: XCTAssertFalse(change(.app("d", 0), false, false), line: line)
      case .remove(let pad): XCTAssertTrue(cursor.remove(pad), line: line)
      case .rate(let rate): XCTAssertTrue(cursor.setRate(rate), line: line)
      case .insert(let block, let pad): XCTAssertTrue(change(block, true, pad), line: line)
      case .replace(let block, let pad): XCTAssertTrue(change(block, false, pad), line: line)
      }
      let parts = try ReleaseFixtures.nativeParts(file)
      XCTAssertEqual(parts.frames, original.frames, line: line)
      XCTAssertEqual(try current(), parts.blocks[index], line: line)
      XCTAssertEqual(
        cursor.offset(), Int64(4 + parts.blocks.prefix(index).reduce(0) { $0 + $1.count }),
        line: line)
      XCTAssertEqual(cursor.last(), index == parts.blocks.count - 1, line: line)
      let layout = parts.blocks.map { b -> String in
        switch b[0] & 127 {
        case 0: return "S" + String(Int(b[14]) << 12 | Int(b[15]) << 4 | Int(b[16]) >> 4)
        case 4:
          XCTAssertEqual(b.dropFirst(), original.blocks[1].dropFirst(), line: line)
          return "V"
        case 1: return "P" + String(b.count - 4)
        case 2:
          XCTAssertEqual(Array(b[5..<8]), [117, 104, 0], line: line)
          XCTAssertTrue(b.dropFirst(8).allSatisfy { $0 == 0 }, line: line)
          return "A" + String(UnicodeScalar(b[4])) + String(b.count - 8)
        default: return "?"
        }
      }
      XCTAssertEqual(layout.joined(separator: " "), expected, line: line)
    }
    try step(.rejectReplace, 0, "S44100 V P1234")
    try step(.next, 1, "S44100 V P1234")
    try step(.next, 2, "S44100 V P1234")
    try step(.insert(.padding(25), false), 3, "S44100 V P1234 P25")
    try step(.previous, 2, "S44100 V P1234 P25")
    try step(.previous, 1, "S44100 V P1234 P25")
    try step(.insert(.padding(30), false), 2, "S44100 V P30 P1234 P25")
    try step(.previous, 1, "S44100 V P30 P1234 P25")
    try step(.previous, 0, "S44100 V P30 P1234 P25")
    try step(.rejectRemove, 0, "S44100 V P30 P1234 P25")
    try step(.next, 1, "S44100 V P30 P1234 P25")
    try step(.next, 2, "S44100 V P30 P1234 P25")
    try step(.remove(true), 1, "S44100 V P30 P1234 P25")
    try step(.next, 2, "S44100 V P30 P1234 P25")
    try step(.remove(false), 1, "S44100 V P1234 P25")
    try step(.next, 2, "S44100 V P1234 P25")
    try step(.next, 3, "S44100 V P1234 P25")
    try step(.remove(true), 2, "S44100 V P1234 P25")
    try step(.next, 3, "S44100 V P1234 P25")
    try step(.remove(false), 2, "S44100 V P1234")
    try step(.previous, 1, "S44100 V P1234")
    try step(.previous, 0, "S44100 V P1234")
    try step(.rate(32000), 0, "S32000 V P1234")
    try step(.next, 1, "S32000 V P1234")
    try step(.insert(.app("e", 0), true), 2, "S32000 V Ae0 P1226")
    try step(.next, 3, "S32000 V Ae0 P1226")
    try step(.replace(.app("f", 0), true), 3, "S32000 V Ae0 Af0 P1218")
    try step(.replace(.app("g", 1000), false), 3, "S32000 V Ae0 Ag1000 P1218")
    try step(.replace(.app("h", 12), false), 3, "S32000 V Ae0 Ah12 P1218")
    try step(.replace(.app("i", 1000), true), 3, "S32000 V Ae0 Ai1000 P230")
    try step(.replace(.app("j", 23), true), 3, "S32000 V Ae0 Aj23 P973 P230")
    try step(.next, 4, "S32000 V Ae0 Aj23 P973 P230")
    try step(.next, 5, "S32000 V Ae0 Aj23 P973 P230")
    try step(.replace(.padding(5), false), 5, "S32000 V Ae0 Aj23 P973 P5")
    try step(.replace(.app("k", 23), false), 5, "S32000 V Ae0 Aj23 P973 Ak23")
    try step(.replace(.padding(27), false), 5, "S32000 V Ae0 Aj23 P973 P27")
    try step(.previous, 4, "S32000 V Ae0 Aj23 P973 P27")
    try step(.remove(false), 3, "S32000 V Ae0 Aj23 P27")
    try step(.remove(false), 2, "S32000 V Ae0 P27")
    try step(.next, 3, "S32000 V Ae0 P27")
    try step(.insert(.padding(5), false), 4, "S32000 V Ae0 P27 P5")
    try step(.previous, 3, "S32000 V Ae0 P27 P5")
    try step(.previous, 2, "S32000 V Ae0 P27 P5")
    try step(.replace(.app("k", 32), true), 2, "S32000 V Ak32 P27 P5")
    try step(.replace(.app("k", 60), true), 2, "S32000 V Ak60 P27 P5")
    try step(.replace(.app("k", 87), true), 2, "S32000 V Ak87 P0 P5")
    try step(.replace(.app("k", 91), true), 2, "S32000 V Ak91 P5")
    try step(.replace(.app("k", 100), true), 2, "S32000 V Ak100")
    try step(.replace(.padding(104), true), 2, "S32000 V P104")
    try step(.insert(.padding(104), false), 3, "S32000 V P104 P104")
    try step(.insert(.padding(5), false), 4, "S32000 V P104 P104 P5")
    try step(.previous, 3, "S32000 V P104 P104 P5")
    try step(.previous, 2, "S32000 V P104 P104 P5")
    try step(.previous, 1, "S32000 V P104 P104 P5")
    try step(.insert(.app("k", 101), true), 2, "S32000 V Ak101 P104 P104 P5")
    try step(.remove(false), 1, "S32000 V P104 P104 P5")
    try step(.insert(.app("k", 97), true), 2, "S32000 V Ak97 P104 P104 P5")
    try step(.remove(false), 1, "S32000 V P104 P104 P5")
    try step(.insert(.app("k", 100), true), 2, "S32000 V Ak100 P104 P5")
    try step(.remove(false), 1, "S32000 V P104 P5")
    try step(.insert(.app("k", 96), true), 2, "S32000 V Ak96 P0 P5")
    try step(.remove(false), 1, "S32000 V P0 P5")
    try step(.next, 2, "S32000 V P0 P5")
    try step(.remove(false), 1, "S32000 V P5")
    try step(.insert(.app("k", 1), true), 2, "S32000 V Ak1")
    XCTAssertFalse(cursor.next())
  }
}
