// Level 2 metadata manipulation from FLAC 1.5.0 src/test_libFLAC/metadata_manip.c.
// See COPYING.Xiph.
import CFLAC
import FLAC
import Foundation
import XCTest

#if canImport(Darwin)
  import Darwin
#else
  import Glibc
#endif

final class MetadataChainTests: XCTestCase {
  private var callbacks: FLAC__IOCallbacks {
    FLAC__IOCallbacks(
      read: { p, size, count, io in fread(p, size, count, io!.assumingMemoryBound(to: FILE.self)) },
      write: { p, size, count, io in fwrite(p, size, count, io!.assumingMemoryBound(to: FILE.self))
      },
      seek: { io, offset, whence in
        fseeko(io!.assumingMemoryBound(to: FILE.self), off_t(offset), whence)
      },
      tell: { io in Int64(ftello(io!.assumingMemoryBound(to: FILE.self))) },
      eof: { io in feof(io!.assumingMemoryBound(to: FILE.self)) }, close: nil)
  }

  private func withFile<T>(
    _ url: URL, _ mode: String, _ body: (UnsafeMutableRawPointer) throws -> T
  ) throws -> T {
    let handle = try XCTUnwrap(fopen(url.path, mode))
    defer { XCTAssertEqual(fclose(handle), 0) }
    return try body(UnsafeMutableRawPointer(handle))
  }

  func testOversizedMergedPadding() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let format = try PCMFormat(sampleRate: 44100, channels: 1, bitsPerSample: 8)
    try FLACEncoder.encode(
      [42], format: format, to: file, metadata: [.padding(0xffffff), .padding(10)])
    let chain = try XCTUnwrap(FLAC__metadata_chain_new())
    defer { FLAC__metadata_chain_delete(chain) }
    XCTAssertEqual(FLAC__metadata_chain_read(chain, file.path), 1)
    FLAC__metadata_chain_merge_padding(chain)
    let it = try XCTUnwrap(FLAC__metadata_iterator_new())
    defer { FLAC__metadata_iterator_delete(it) }
    FLAC__metadata_iterator_init(it, chain)
    while FLAC__metadata_iterator_next(it) != 0 {}
    let pad = try XCTUnwrap(FLAC__metadata_iterator_get_block(it))
    XCTAssertEqual(pad.pointee.length, 0xffffff + 14)
    for usePadding: Int32 in [0, 1] {
      XCTAssertEqual(FLAC__metadata_chain_check_if_tempfile_needed(chain, usePadding), 1)
    }
    XCTAssertEqual(FLAC__metadata_chain_write(chain, 1, 0), 1)
    XCTAssertEqual(pad.pointee.length, 0xffffff)
    XCTAssertEqual(FLAC__metadata_chain_check_if_tempfile_needed(chain, 1), 0)
    XCTAssertEqual(try FLACMetadata(file: file).blocks.last, .padding(0xffffff))
  }

  func testReleaseLevelTwoEdits() throws {
    for fileBased in [true, false] {
      for newFile in [true, false] {
        try exerciseChain(fileBased: fileBased, newFile: newFile, ogg: false)
      }
      try exerciseChain(fileBased: fileBased, newFile: false, ogg: true)
    }
  }

  func testReleaseLevelTwoWriteMethodErrors() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let format = try PCMFormat(sampleRate: 44100, channels: 1, bitsPerSample: 8)
    try FLACEncoder.encode([1], format: format, to: file, metadata: [.padding(1234)])
    let chain = try XCTUnwrap(FLAC__metadata_chain_new())
    defer { FLAC__metadata_chain_delete(chain) }
    func mismatch(_ result: Int32, line: UInt = #line) {
      XCTAssertEqual(result, 0, line: line)
      XCTAssertEqual(
        FLAC__metadata_chain_status(chain), FLAC__METADATA_CHAIN_STATUS_READ_WRITE_MISMATCH,
        line: line)
      XCTAssertEqual(FLAC__metadata_chain_status(chain), FLAC__METADATA_CHAIN_STATUS_OK, line: line)
    }
    XCTAssertEqual(FLAC__metadata_chain_read(chain, file.path), 1)
    mismatch(FLAC__metadata_chain_write_with_callbacks(chain, 0, nil, callbacks))
    XCTAssertEqual(FLAC__metadata_chain_read(chain, file.path), 1)
    mismatch(
      FLAC__metadata_chain_write_with_callbacks_and_tempfile(
        chain, 0, nil, callbacks, nil, callbacks))
    func readWithCallbacks() throws {
      let ok = try withFile(file, "rb") {
        FLAC__metadata_chain_read_with_callbacks(chain, $0, callbacks)
      }
      XCTAssertEqual(ok, 1)
    }
    try readWithCallbacks()
    mismatch(FLAC__metadata_chain_write(chain, 0, 0))
    try readWithCallbacks()
    mismatch(FLAC__metadata_chain_write_new_file(chain, nil, 0))
    try readWithCallbacks()
    let cursor = try XCTUnwrap(FLAC__metadata_iterator_new())
    defer { FLAC__metadata_iterator_delete(cursor) }
    FLAC__metadata_iterator_init(cursor, chain)
    XCTAssertEqual(FLAC__metadata_iterator_next(cursor), 1)
    XCTAssertEqual(FLAC__metadata_iterator_delete_block(cursor, 0), 1)
    XCTAssertEqual(FLAC__metadata_chain_check_if_tempfile_needed(chain, 0), 1)
    XCTAssertEqual(FLAC__metadata_chain_write_with_callbacks(chain, 0, nil, callbacks), 0)
    XCTAssertEqual(FLAC__metadata_chain_status(chain), FLAC__METADATA_CHAIN_STATUS_WRONG_WRITE_CALL)
  }

  private func exerciseChain(fileBased: Bool, newFile: Bool, ogg: Bool) throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let other = file.appendingPathExtension("new")
    defer {
      try? FileManager.default.removeItem(at: file)
      try? FileManager.default.removeItem(at: other)
    }
    let format = try PCMFormat(sampleRate: 44100, channels: 1, bitsPerSample: 8)
    let pcm = (0..<8000).map { Int32($0 % 128) }
    let original = try FLACEncoder.encode(
      pcm, format: format, container: ogg ? .ogg(serialNumber: 123) : .native,
      metadata: [.padding(1234)])
    try Data(original).write(to: file)
    try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: file.path)
    let chain = try XCTUnwrap(FLAC__metadata_chain_new())
    defer { FLAC__metadata_chain_delete(chain) }
    if fileBased {
      XCTAssertEqual(
        ogg
          ? FLAC__metadata_chain_read_ogg(chain, file.path)
          : FLAC__metadata_chain_read(chain, file.path), 1)
    } else {
      let ok = try withFile(file, "rb") { input in
        ogg
          ? FLAC__metadata_chain_read_ogg_with_callbacks(chain, input, callbacks)
          : FLAC__metadata_chain_read_with_callbacks(chain, input, callbacks)
      }
      XCTAssertEqual(ok, 1)
    }
    let cursor = try XCTUnwrap(FLAC__metadata_iterator_new())
    defer { FLAC__metadata_iterator_delete(cursor) }
    FLAC__metadata_iterator_init(cursor, chain)

    func check(_ expected: String, _ index: Int, line: UInt = #line) throws {
      let scan = try XCTUnwrap(FLAC__metadata_iterator_new(), line: line)
      defer { FLAC__metadata_iterator_delete(scan) }
      FLAC__metadata_iterator_init(scan, chain)
      var layout: [String] = []
      repeat {
        let pointer = try XCTUnwrap(FLAC__metadata_iterator_get_block(scan), line: line)
        if layout.count == index {
          XCTAssertEqual(pointer, FLAC__metadata_iterator_get_block(cursor), line: line)
        }
        let block = pointer.pointee
        switch block.type {
        case FLAC__METADATA_TYPE_STREAMINFO:
          layout.append("S" + String(block.data.stream_info.sample_rate))
        case FLAC__METADATA_TYPE_VORBIS_COMMENT: layout.append("V")
        case FLAC__METADATA_TYPE_PADDING: layout.append("P" + String(block.length))
        case FLAC__METADATA_TYPE_APPLICATION:
          XCTAssertEqual(block.data.application.id.0, 100, line: line)
          XCTAssertEqual(block.data.application.id.1, 117, line: line)
          XCTAssertEqual(block.data.application.id.2, 104, line: line)
          XCTAssertEqual(block.data.application.id.3, 0, line: line)
          let bytes = UnsafeBufferPointer(
            start: block.data.application.data, count: Int(block.length) - 4)
          XCTAssertTrue(bytes.allSatisfy { $0 == 0 }, line: line)
          layout.append("Ad" + String(bytes.count))
        default: XCTFail("Unexpected block", line: line)
        }
        let advanced = FLAC__metadata_iterator_next(scan) != 0
        XCTAssertEqual(block.is_last != 0, !advanced, line: line)
        if !advanced { break }
      } while true
      XCTAssertEqual(layout.joined(separator: " "), expected, line: line)
    }
    try check("S44100 V P1234", 0)
    if ogg { return }

    try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
    let offset = try FLACMetadata(original).audioOffset
    var disk = Data(original)
    func save(_ padding: Bool, preserve: Bool = false, line: UInt = #line) throws {
      let flag: Int32 = padding ? 1 : 0
      let temporary = !fileBased && FLAC__metadata_chain_check_if_tempfile_needed(chain, flag) != 0
      if fileBased {
        let ok =
          newFile
          ? FLAC__metadata_chain_write_new_file(chain, other.path, flag)
          : FLAC__metadata_chain_write(chain, flag, preserve ? 1 : 0)
        XCTAssertEqual(ok, 1, line: line)
      } else if newFile || temporary {
        let ok = try withFile(file, "rb") { input in
          try withFile(other, "wb") { output in
            FLAC__metadata_chain_write_with_callbacks_and_tempfile(
              chain, flag, input, callbacks, output, callbacks)
          }
        }
        XCTAssertEqual(ok, 1, line: line)
      } else {
        let ok = try withFile(file, "r+b") {
          FLAC__metadata_chain_write_with_callbacks(chain, flag, $0, callbacks)
        }
        XCTAssertEqual(ok, 1, line: line)
      }
      if newFile || temporary {
        XCTAssertEqual(try Data(contentsOf: file), disk, line: line)
        XCTAssertEqual(rename(other.path, file.path), 0, line: line)
      }
      disk = try Data(contentsOf: file)
      let header = try FLACMetadata(Array(disk))
      XCTAssertEqual(
        Array(disk.dropFirst(header.audioOffset)), Array(original.dropFirst(offset)), line: line)
      // Read back the physical header independently of the live native chain.
      let reread = try XCTUnwrap(FLAC__metadata_chain_new(), line: line)
      defer { FLAC__metadata_chain_delete(reread) }
      XCTAssertEqual(FLAC__metadata_chain_read(reread, file.path), 1, line: line)
      let left = try XCTUnwrap(FLAC__metadata_iterator_new())
      let right = try XCTUnwrap(FLAC__metadata_iterator_new())
      defer {
        FLAC__metadata_iterator_delete(left)
        FLAC__metadata_iterator_delete(right)
      }
      FLAC__metadata_iterator_init(left, chain)
      FLAC__metadata_iterator_init(right, reread)
      repeat {
        XCTAssertEqual(
          FLAC__metadata_object_is_equal(
            FLAC__metadata_iterator_get_block(left), FLAC__metadata_iterator_get_block(right)), 1,
          line: line)
        let next = FLAC__metadata_iterator_next(left)
        XCTAssertEqual(next, FLAC__metadata_iterator_next(right), line: line)
        if next == 0 { break }
      } while true
    }

    func move(_ forward: Bool, _ index: Int, _ state: String, line: UInt = #line) throws {
      XCTAssertEqual(
        forward ? FLAC__metadata_iterator_next(cursor) : FLAC__metadata_iterator_prev(cursor), 1,
        line: line)
      try check(state, index, line: line)
    }
    func insert(_ length: UInt32, after: Bool, allowed: Bool = true, line: UInt = #line) throws {
      let pad = try XCTUnwrap(FLAC__metadata_object_new(FLAC__METADATA_TYPE_PADDING))
      pad.pointee.length = length
      let ok =
        after
        ? FLAC__metadata_iterator_insert_block_after(cursor, pad)
        : FLAC__metadata_iterator_insert_block_before(cursor, pad)
      if ok == 0 { FLAC__metadata_object_delete(pad) }
      XCTAssertEqual(ok != 0, allowed, line: line)
    }

    let info = try XCTUnwrap(FLAC__metadata_iterator_get_block(cursor))
    info.pointee.data.stream_info.sample_rate = 32000
    try save(false, preserve: true)
    try check("S32000 V P1234", 0)
    try move(true, 1, "S32000 V P1234")
    try move(true, 2, "S32000 V P1234")
    let applications: [(Int, Bool, String)] = [
      (1230, false, ""), (26, false, ""), (28, false, ""), (36, false, ""),
      (33, true, ""), (29, true, " P0"), (16, true, " P13"), (50, true, " P13"),
      (56, true, " P7"), (67, true, ""),
    ]
    for (length, padding, tail) in applications {
      let app = try XCTUnwrap(
        length == 1230
          ? FLAC__metadata_object_new(FLAC__METADATA_TYPE_APPLICATION)
          : FLAC__metadata_object_clone(FLAC__metadata_iterator_get_block(cursor)))
      app.pointee.data.application.id = (100, 117, 104, 0)
      var data = [UInt8](repeating: 0, count: length)
      XCTAssertEqual(FLAC__metadata_object_application_set_data(app, &data, UInt32(length), 1), 1)
      XCTAssertEqual(FLAC__metadata_iterator_set_block(cursor, app), 1)
      try save(padding)
      try check("S32000 V Ad" + String(length) + tail, 2)
    }
    try move(false, 1, "S32000 V Ad67")
    try move(false, 0, "S32000 V Ad67")
    try insert(30, after: false, allowed: false)
    try move(true, 1, "S32000 V Ad67")
    try insert(30, after: true)
    try check("S32000 V P30 Ad67", 2)
    try insert(17, after: false)
    try check("S32000 V P17 P30 Ad67", 2)
    try insert(0, after: false)
    let middle = "S32000 V P0 P17 P30 Ad67"
    try check(middle, 2)
    for index in 3...5 { try move(true, index, middle) }
    try insert(57, after: true)
    try check(middle + " P57", 6)
    try insert(99, after: false)
    try check(middle + " P99 P57", 6)
    FLAC__metadata_chain_merge_padding(chain)
    FLAC__metadata_iterator_init(cursor, chain)
    try save(true)
    try check("S32000 V P55 Ad67 P160", 0)
    FLAC__metadata_chain_sort_padding(chain)
    FLAC__metadata_iterator_init(cursor, chain)
    try save(true)
    try check("S32000 V Ad67 P219", 0)
    try move(true, 1, "S32000 V Ad67 P219")
    try move(true, 2, "S32000 V Ad67 P219")
    for (replace, state) in [
      (1, "S32000 V P71 P219"), (0, "S32000 V P219"), (1, "S32000 V P219"), (0, "S32000 V"),
    ] {
      XCTAssertEqual(FLAC__metadata_iterator_delete_block(cursor, Int32(replace)), 1)
      try check(state, 1)
      if state != "S32000 V" { try move(true, 2, state) }
    }
    try move(false, 0, "S32000 V")
    XCTAssertEqual(FLAC__metadata_iterator_delete_block(cursor, 0), 0)
    FLAC__metadata_chain_merge_padding(chain)
    try save(false)
    try check("S32000 V", 0)
    FLAC__metadata_chain_sort_padding(chain)
    try save(false)
    try check("S32000 V", 0)
  }
}
