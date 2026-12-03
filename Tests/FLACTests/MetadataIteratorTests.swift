// The level 1 operation sequence and expected block layouts from FLAC 1.5.0
// src/test_libFLAC/metadata_manip.c. See COPYING.Xiph.
import FLAC
import Foundation
import XCTest

final class MetadataIteratorTests: XCTestCase {
  private enum Operation {
    case next, previous, rejectRemove, rejectReplace
    case remove(Bool)
    case insert(MetadataBlock, Bool)
    case replace(MetadataBlock, Bool)
    case rate(Int)
  }

  func testMetadataDeliveredAtLastHeaderByte() throws {
    let format = try PCMFormat(sampleRate: 8000, channels: 1, bitsPerSample: 8)
    let bytes = try FLACEncoder.encode([1], format: format, metadata: [.padding(8201)])
    let header = try FLACMetadata(bytes)
    let decoder = FLACDecoder { _ in }
    try decoder.feed(Array(bytes.prefix(header.audioOffset - 1)))
    XCTAssertNil(decoder.metadata)
    try decoder.feed([bytes[header.audioOffset - 1]])
    XCTAssertEqual(decoder.metadata?.blocks, header.blocks)
    try decoder.feed(Array(bytes.dropFirst(header.audioOffset)))
    try decoder.finish()
  }

  func testReleaseLevelOneEdits() throws {
    let format = try PCMFormat(sampleRate: 44100, channels: 1, bitsPerSample: 16)
    let bytes = try FLACEncoder.encode([3, 0, -5], format: format, metadata: [.padding(1234)])
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try Data(bytes).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    let original = try FLACMetadata(bytes)
    let frames = bytes[original.audioOffset...]
    let iterator = try FLACMetadataIterator(file: file)
    let stale = try FLACMetadataIterator(file: file)
    XCTAssertFalse(iterator.previous())
    func app(_ initial: Character, _ count: Int) -> MetadataBlock {
      // Upstream starts with "duh\0" and alters the first byte to distinguish blocks.
      .application(
        id: UInt32(initial.asciiValue!) << 24 | 0x0075_6800, data: Array(repeating: 0, count: count)
      )
    }
    func step(_ operation: Operation, _ index: Int, _ layout: String, line: UInt = #line) throws {
      switch operation {
      case .next: XCTAssertTrue(iterator.next(), line: line)
      case .previous: XCTAssertTrue(iterator.previous(), line: line)
      case .rejectReplace: XCTAssertThrowsError(try iterator.replace(with: app("d", 0)), line: line)
      case .rejectRemove: XCTAssertThrowsError(try iterator.remove(), line: line)
      case .remove(let pad): try iterator.remove(replaceWithPadding: pad)
      case .insert(let block, let pad): try iterator.insertAfter(block, usePadding: pad)
      case .replace(let block, let pad): try iterator.replace(with: block, usePadding: pad)
      case .rate(let rate):
        guard case .streamInfo(var info) = iterator.current else {
          return XCTFail("STREAMINFO expected", line: line)
        }
        info.format = try PCMFormat(
          sampleRate: rate, channels: format.channels, bitsPerSample: format.bitsPerSample)
        try iterator.replace(with: .streamInfo(info))
      }
      let onDisk = Array(try Data(contentsOf: file))
      let header = try FLACMetadata(onDisk)
      let blocks: [MetadataBlock] = [.streamInfo(header.streamInfo)] + header.blocks
      let symbols: [String] = blocks.map {
        switch $0 {
        case .streamInfo(let s): return "S\(s.format.sampleRate)"
        case .comments:
          XCTAssertEqual($0, original.blocks[0], line: line)
          return "V"
        case .padding(let n): return "P\(n)"
        case .application(let id, let data):
          let letter = Character(UnicodeScalar(UInt8(id >> 24)))
          XCTAssertEqual($0, app(letter, data.count), line: line)
          return "A\(letter)\(data.count)"
        default: return "?"
        }
      }
      XCTAssertEqual(layout, symbols.joined(separator: " "), line: line)
      XCTAssertEqual(iterator.index, index, line: line)
      XCTAssertEqual(iterator.current, blocks[index], line: line)
      XCTAssertEqual(iterator.isLast, index == blocks.count - 1, line: line)
      XCTAssertEqual(frames, onDisk[header.audioOffset...], line: line)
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
    try step(.insert(app("e", 0), true), 2, "S32000 V Ae0 P1226")
    try step(.next, 3, "S32000 V Ae0 P1226")
    try step(.replace(app("f", 0), true), 3, "S32000 V Ae0 Af0 P1218")
    try step(.replace(app("g", 1000), false), 3, "S32000 V Ae0 Ag1000 P1218")
    try step(.replace(app("h", 12), false), 3, "S32000 V Ae0 Ah12 P1218")
    try step(.replace(app("i", 1000), true), 3, "S32000 V Ae0 Ai1000 P230")
    try step(.replace(app("j", 23), true), 3, "S32000 V Ae0 Aj23 P973 P230")
    try step(.next, 4, "S32000 V Ae0 Aj23 P973 P230")
    try step(.next, 5, "S32000 V Ae0 Aj23 P973 P230")
    try step(.replace(.padding(5), false), 5, "S32000 V Ae0 Aj23 P973 P5")
    try step(.replace(app("k", 23), false), 5, "S32000 V Ae0 Aj23 P973 Ak23")
    try step(.replace(.padding(27), false), 5, "S32000 V Ae0 Aj23 P973 P27")
    try step(.previous, 4, "S32000 V Ae0 Aj23 P973 P27")
    try step(.remove(false), 3, "S32000 V Ae0 Aj23 P27")
    try step(.remove(false), 2, "S32000 V Ae0 P27")
    try step(.next, 3, "S32000 V Ae0 P27")
    try step(.insert(.padding(5), false), 4, "S32000 V Ae0 P27 P5")
    try step(.previous, 3, "S32000 V Ae0 P27 P5")
    try step(.previous, 2, "S32000 V Ae0 P27 P5")
    try step(.replace(app("k", 32), true), 2, "S32000 V Ak32 P27 P5")
    try step(.replace(app("k", 60), true), 2, "S32000 V Ak60 P27 P5")
    try step(.replace(app("k", 87), true), 2, "S32000 V Ak87 P0 P5")
    try step(.replace(app("k", 91), true), 2, "S32000 V Ak91 P5")
    try step(.replace(app("k", 100), true), 2, "S32000 V Ak100")
    try step(.replace(.padding(104), true), 2, "S32000 V P104")
    try step(.insert(.padding(104), false), 3, "S32000 V P104 P104")
    try step(.insert(.padding(5), false), 4, "S32000 V P104 P104 P5")
    try step(.previous, 3, "S32000 V P104 P104 P5")
    try step(.previous, 2, "S32000 V P104 P104 P5")
    try step(.previous, 1, "S32000 V P104 P104 P5")
    try step(.insert(app("k", 101), true), 2, "S32000 V Ak101 P104 P104 P5")
    try step(.remove(false), 1, "S32000 V P104 P104 P5")
    try step(.insert(app("k", 97), true), 2, "S32000 V Ak97 P104 P104 P5")
    try step(.remove(false), 1, "S32000 V P104 P104 P5")
    try step(.insert(app("k", 100), true), 2, "S32000 V Ak100 P104 P5")
    try step(.remove(false), 1, "S32000 V P104 P5")
    try step(.insert(app("k", 96), true), 2, "S32000 V Ak96 P0 P5")
    try step(.remove(false), 1, "S32000 V P0 P5")
    try step(.next, 2, "S32000 V P0 P5")
    try step(.remove(false), 1, "S32000 V P5")
    try step(.insert(app("k", 1), true), 2, "S32000 V Ak1")
    XCTAssertFalse(iterator.next())
    XCTAssertThrowsError(try stale.insertAfter(.padding(4)))
  }
}
