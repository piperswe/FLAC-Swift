// FLAC 1.5.0 src/test_libFLAC++/metadata_manip.cpp level two.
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

final class WrapperChainTests: XCTestCase {
  private var callbacks: FLAC__IOCallbacks {
    FLAC__IOCallbacks(
      read: { p, s, n, f in fread(p, s, n, f!.assumingMemoryBound(to: FILE.self)) },
      write: { p, s, n, f in fwrite(p, s, n, f!.assumingMemoryBound(to: FILE.self)) },
      seek: { f, offset, whence in
        fseeko(f!.assumingMemoryBound(to: FILE.self), off_t(offset), whence)
      },
      tell: { f in Int64(ftello(f!.assumingMemoryBound(to: FILE.self))) },
      eof: { f in feof(f!.assumingMemoryBound(to: FILE.self)) }, close: nil)
  }
  private func withFile<T>(
    _ url: URL, _ mode: String, _ operation: (UnsafeMutableRawPointer) throws -> T
  ) throws -> T {
    let file = try XCTUnwrap(fopen(url.path, mode))
    defer { XCTAssertEqual(fclose(file), 0) }
    return try operation(UnsafeMutableRawPointer(file))
  }

  func testReleaseChainEdits() throws {
    for filename in [true, false] {
      for newFile in [true, false] {
        try exercise(filename: filename, newFile: newFile, ogg: false)
      }
      try exercise(filename: filename, newFile: false, ogg: true)
    }
  }

  private func exercise(filename: Bool, newFile: Bool, ogg: Bool) throws {
    let ext = ogg ? "oga" : "flac"
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      .appendingPathExtension(ext)
    let other = file.appendingPathExtension("new")
    try FileManager.default.copyItem(at: ReleaseFixtures.file("metadata-plain." + ext), to: file)
    defer {
      try? FileManager.default.removeItem(at: file)
      try? FileManager.default.removeItem(at: other)
    }
    try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: file.path)
    let chain = inspection.ChainView.make()
    defer { chain.destroy() }
    XCTAssertTrue(chain.valid())
    if filename {
      XCTAssertTrue(chain.read(file.path, ogg))
    } else {
      XCTAssertTrue(try withFile(file, "rb") { chain.readIO($0, callbacks, ogg) })
    }
    let cursor = inspection.ChainCursor.make()
    defer { cursor.destroy() }
    XCTAssertTrue(cursor.valid())
    cursor.start(chain)

    func chainBlocks() throws -> [[UInt8]] {
      let scan = inspection.ChainCursor.make()
      defer { scan.destroy() }
      scan.start(chain)
      var blocks: [[UInt8]] = []
      repeat {
        let block = try XCTUnwrap(scan.block())
        let raw = try XCTUnwrap(FLAC__metadata_object_get_raw(block))
        blocks.append(Array(UnsafeBufferPointer(start: raw, count: Int(block.pointee.length) + 4)))
        free(raw)
      } while scan.next()
      return blocks
    }
    func check(_ layout: String, _ index: Int) throws {
      let blocks = try chainBlocks()
      let labels: [String] = blocks.map { bytes in
        switch bytes[0] & 127 {
        case 0:
          return "S" + String(Int(bytes[14]) << 12 | Int(bytes[15]) << 4 | Int(bytes[16]) >> 4)
        case 1: return "P" + String(bytes.count - 4)
        case 2:
          XCTAssertEqual(Array(bytes[4..<8]), [100, 117, 104, 0])
          XCTAssertTrue(bytes.dropFirst(8).allSatisfy { $0 == 0 })
          return "Ad" + String(bytes.count - 8)
        case 4: return "V"
        default: return "?"
        }
      }
      XCTAssertEqual(labels.joined(separator: " "), layout)
      let current = try XCTUnwrap(cursor.block())
      let raw = try XCTUnwrap(FLAC__metadata_object_get_raw(current))
      defer { free(raw) }
      XCTAssertEqual(
        Array(UnsafeBufferPointer(start: raw, count: Int(current.pointee.length) + 4)),
        blocks[index])
    }
    try check("S44100 V P1234", 0)
    try verifyMetadataFile(file, expected: chainBlocks())
    if ogg { return }
    let original = try ReleaseFixtures.nativeParts(file)
    try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
    var disk = try Data(contentsOf: file)
    try ReleaseFixtures.exerciseChain { action in
      switch action {
      case .sampleRate(let rate): XCTAssertTrue(cursor.setRate(rate))
      case .application(let length):
        XCTAssertTrue(cursor.application([UInt8](repeating: 0, count: length), UInt32(length)))
      case .move(let forward): XCTAssertTrue(forward ? cursor.next() : cursor.prev())
      case .insertPadding(let size, let after, let allowed):
        XCTAssertEqual(cursor.insertPadding(size, after), allowed)
      case .delete(let replace, let allowed): XCTAssertEqual(cursor.remove(replace), allowed)
      case .mergePadding:
        chain.merge()
        cursor.start(chain)
      case .sortPadding:
        chain.sort()
        cursor.start(chain)
      case .verify(let layout, let index): try check(layout, index)
      case .write(let pad, let preserve):
        let temporary = !filename && chain.temp(pad)
        if filename {
          XCTAssertTrue(newFile ? chain.writeNew(other.path, pad) : chain.write(pad, preserve))
        } else if temporary || newFile {
          let ok = try withFile(file, "rb") { input in
            try withFile(other, "wb") { chain.writeTemp(pad, input, $0, callbacks) }
          }
          XCTAssertTrue(ok)
        } else {
          XCTAssertTrue(try withFile(file, "r+b") { chain.writeIO(pad, $0, callbacks) })
        }
        if temporary || newFile {
          XCTAssertEqual(try Data(contentsOf: file), disk)
          XCTAssertEqual(rename(other.path, file.path), 0)
        }
        disk = try Data(contentsOf: file)
        let parts = try ReleaseFixtures.nativeParts(file)
        XCTAssertEqual(parts.frames, original.frames)
        let expected = try chainBlocks()
        XCTAssertEqual(parts.blocks, expected)
        try verifyMetadataFile(file, expected: expected)
      }
    }
  }

  func testReleaseWrongWriteMethods() throws {
    let file = try ReleaseFixtures.file("metadata-plain.flac")
    let chain = inspection.ChainView.make()
    defer { chain.destroy() }
    func readIO() throws {
      XCTAssertTrue(try withFile(file, "rb") { chain.readIO($0, callbacks, false) })
    }
    func mismatch(_ ok: Bool) {
      XCTAssertFalse(ok)
      XCTAssertEqual(chain.status(), FLAC__METADATA_CHAIN_STATUS_READ_WRITE_MISMATCH)
    }
    XCTAssertTrue(chain.read(file.path, false))
    mismatch(chain.writeIO(false, nil, callbacks))
    XCTAssertTrue(chain.read(file.path, false))
    mismatch(chain.writeTemp(false, nil, nil, callbacks))
    try readIO()
    mismatch(chain.write(false, false))
    try readIO()
    mismatch(chain.writeNew(file.appendingPathExtension("new").path, false))
    try readIO()
    XCTAssertFalse(chain.temp(false))
    try readIO()
    let cursor = inspection.ChainCursor.make()
    defer { cursor.destroy() }
    cursor.start(chain)
    XCTAssertTrue(cursor.next())
    XCTAssertTrue(cursor.remove(false))
    XCTAssertTrue(chain.temp(false))
    XCTAssertFalse(chain.writeIO(false, nil, callbacks))
    XCTAssertEqual(chain.status(), FLAC__METADATA_CHAIN_STATUS_WRONG_WRITE_CALL)
  }
}
