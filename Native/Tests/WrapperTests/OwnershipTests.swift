// Constructor, assignment and clone cases in FLAC 1.5.0 metadata_object.cpp.
// The fixture contains get_raw() output from the seven upstream init_metadata_blocks_() objects.
import CFLAC
import FLACXX
import Foundation
import WrapperInspection
import XCTest

private typealias Raw = FLAC__StreamMetadata
private typealias Pointer = UnsafeMutablePointer<Raw>

private func exercise<T>(
  _ raw: Pointer, defaultLength: UInt32, empty: () -> T, reference: (Raw) -> T,
  pointer: (UnsafePointer<Raw>) -> T, taking: (Pointer, Bool) -> T,
  length: (T) -> UInt32, valid: (T) -> Bool,
  equals: (T, UnsafePointer<Raw>?) -> Bool, unequalRef: (T, Raw) -> Bool, unequal: (T, T) -> Bool,
  assign: (inout T, Pointer?, Bool) -> Void, assignRef: (inout T, Raw) -> Void,
  assignPtr: (inout T, UnsafePointer<Raw>?) -> Void, assignBlock: (inout T, T) -> Void,
  cloneEqual: (T) -> Bool, line: UInt = #line
) throws {
  let block = empty()
  XCTAssertTrue(valid(block), line: line)
  XCTAssertEqual(length(block), defaultLength, line: line)
  let copy = block
  XCTAssertFalse(unequal(copy, block), line: line)
  XCTAssertFalse(unequalRef(reference(raw.pointee), raw.pointee), line: line)
  XCTAssertTrue(equals(pointer(UnsafePointer(raw)), raw), line: line)
  for copy in [true, false] {
    let input = try XCTUnwrap(copy ? raw : FLAC__metadata_object_clone(raw))
    let constructed = taking(input, copy)
    XCTAssertTrue(valid(constructed), line: line)
    XCTAssertTrue(equals(constructed, raw), line: line)
    let other = try XCTUnwrap(copy ? raw : FLAC__metadata_object_clone(raw))
    var assigned = empty()
    assign(&assigned, other, copy)
    XCTAssertTrue(valid(assigned), line: line)
    XCTAssertTrue(equals(assigned, raw), line: line)
    XCTAssertTrue(cloneEqual(assigned), line: line)
  }
  var assigned = empty()
  assignRef(&assigned, raw.pointee)
  XCTAssertTrue(equals(assigned, raw), line: line)
  assignPtr(&assigned, raw)
  XCTAssertTrue(equals(assigned, raw), line: line)
  assignBlock(&assigned, block)
  XCTAssertFalse(unequal(assigned, block), line: line)
}

final class WrapperOwnershipTests: XCTestCase {
  func testReleaseConstructorsAssignmentsAndClones() throws {
    let url = try XCTUnwrap(
      Bundle.module.url(
        forResource: "metadata-objects", withExtension: "bin", subdirectory: "Fixtures"))
    let bytes = Array(try Data(contentsOf: url))
    var offset = 0
    for kind in 0...6 {
      XCTAssertEqual(Int(bytes[offset] & 127), kind)
      let length =
        Int(bytes[offset + 1]) << 16 | Int(bytes[offset + 2]) << 8 | Int(bytes[offset + 3])
      var serialized = Array(bytes[offset..<offset + 4 + length])
      offset += serialized.count
      let raw = try XCTUnwrap(FLAC__metadata_object_set_raw(&serialized, UInt32(serialized.count)))
      defer { FLAC__metadata_object_delete(raw) }
      switch kind {
      case 0:
        typealias B = FLAC.Metadata.StreamInfo
        typealias I = inspection.StreamInfo
        try exercise(
          raw, defaultLength: 34, empty: B.init, reference: B.init, pointer: B.init,
          taking: B.init, length: I.length, valid: I.valid, equals: I.equals,
          unequalRef: I.unequalRef, unequal: I.unequal, assign: I.assign,
          assignRef: I.assignRef, assignPtr: I.assignPtr, assignBlock: I.assignBlock,
          cloneEqual: I.cloneEqual)
      case 1:
        typealias B = FLAC.Metadata.Padding
        typealias I = inspection.Padding
        try exercise(
          raw, defaultLength: 0, empty: B.init, reference: B.init, pointer: B.init,
          taking: B.init, length: I.length, valid: I.valid, equals: I.equals,
          unequalRef: I.unequalRef, unequal: I.unequal, assign: I.assign,
          assignRef: I.assignRef, assignPtr: I.assignPtr, assignBlock: I.assignBlock,
          cloneEqual: I.cloneEqual)
      case 2:
        typealias B = FLAC.Metadata.Application
        typealias I = inspection.Application
        try exercise(
          raw, defaultLength: 4, empty: B.init, reference: B.init, pointer: B.init,
          taking: B.init, length: I.length, valid: I.valid, equals: I.equals,
          unequalRef: I.unequalRef, unequal: I.unequal, assign: I.assign,
          assignRef: I.assignRef, assignPtr: I.assignPtr, assignBlock: I.assignBlock,
          cloneEqual: I.cloneEqual)
      case 3:
        typealias B = FLAC.Metadata.SeekTable
        typealias I = inspection.SeekTable
        try exercise(
          raw, defaultLength: 0, empty: B.init, reference: B.init, pointer: B.init,
          taking: B.init, length: I.length, valid: I.valid, equals: I.equals,
          unequalRef: I.unequalRef, unequal: I.unequal, assign: I.assign,
          assignRef: I.assignRef, assignPtr: I.assignPtr, assignBlock: I.assignBlock,
          cloneEqual: I.cloneEqual)
      case 4:
        typealias B = FLAC.Metadata.VorbisComment
        typealias I = inspection.VorbisComment
        try exercise(
          raw, defaultLength: 40, empty: B.init, reference: B.init, pointer: B.init,
          taking: B.init, length: I.length, valid: I.valid, equals: I.equals,
          unequalRef: I.unequalRef, unequal: I.unequal, assign: I.assign,
          assignRef: I.assignRef, assignPtr: I.assignPtr, assignBlock: I.assignBlock,
          cloneEqual: I.cloneEqual)
      case 5:
        typealias B = FLAC.Metadata.CueSheet
        typealias I = inspection.CueSheet
        try exercise(
          raw, defaultLength: 396, empty: B.init, reference: B.init, pointer: B.init,
          taking: B.init, length: I.length, valid: I.valid, equals: I.equals,
          unequalRef: I.unequalRef, unequal: I.unequal, assign: I.assign,
          assignRef: I.assignRef, assignPtr: I.assignPtr, assignBlock: I.assignBlock,
          cloneEqual: I.cloneEqual)
      case 6:
        typealias B = FLAC.Metadata.Picture
        typealias I = inspection.Picture
        try exercise(
          raw, defaultLength: 32, empty: B.init, reference: B.init, pointer: B.init,
          taking: B.init, length: I.length, valid: I.valid, equals: I.equals,
          unequalRef: I.unequalRef, unequal: I.unequal, assign: I.assign,
          assignRef: I.assignRef, assignPtr: I.assignPtr, assignBlock: I.assignBlock,
          cloneEqual: I.cloneEqual)
      default: XCTFail("Unexpected metadata type")
      }
    }
    XCTAssertEqual(offset, bytes.count)
  }
}
