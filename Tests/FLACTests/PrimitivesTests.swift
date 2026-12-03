// Test vectors from FLAC 1.5.0 src/test_libFLAC. See COPYING.GPL.
import XCTest

@_spi(Native) @testable import FLAC

final class PrimitivesTests: XCTestCase {
  func testByteOrder() {
    func check<T: FixedWidthInteger>(_ value: T) {
      XCTAssertNotEqual(value.byteSwapped, value)
      XCTAssertEqual(value.byteSwapped.byteSwapped, value)
    }
    check(Int16(0x1234))
    check(UInt16(0xabcd))
    check(Int32(0x12345678))
    check(UInt32(0xabcdef01))
    XCTAssertEqual(withUnsafeBytes(of: UInt16(0x1234).littleEndian, Array.init), [0x34, 0x12])
    XCTAssertEqual(withUnsafeBytes(of: UInt32(0x12345678).littleEndian, Array.init), [0x78, 0x56, 0x34, 0x12])
  }

  func testBitReaderLifetimeAndReset() throws {
    // The Swift reader initializes its buffer in its constructor and releases it on scope exit.
    var reader: BitReader? = BitReader([])
    XCTAssertEqual(reader?.remaining, 0)
    reader = nil
    XCTAssertNil(reader)
    for _ in 0..<2 {
      reader = BitReader([0xb5])
      XCTAssertEqual(try reader?.read(3), 5)
      let saved = reader
      reader = BitReader([])
      XCTAssertEqual(reader?.bit, 0)
      XCTAssertThrowsError(try reader?.read(1))
      reader = saved
      XCTAssertEqual(try reader?.read(5), 21)
      reader = nil
    }
  }

  func testBitWriterLifetimeAndReset() {
    var writer: BitWriter? = BitWriter()
    XCTAssertEqual(writer?.bytes, [])
    writer = nil
    XCTAssertNil(writer)
    for _ in 0..<2 {
      writer = BitWriter()
      writer?.put(0xab, 8)
      writer?.put(5, 3)
      var saved = writer
      writer = BitWriter()
      writer?.put(0x42, 8)
      XCTAssertEqual(writer?.bytes, [0x42])
      saved?.align()
      XCTAssertEqual(saved?.bytes, [0xab, 0xa0])
      writer = nil
    }
  }

  func testMD5Finalization() {
    let empty: [UInt8] = [0xd4, 0x1d, 0x8c, 0xd9, 0x8f, 0, 0xb2, 4, 0xe9, 0x80, 9, 0x98, 0xec, 0xf8, 0x42, 0x7e]
    for bytes in [[], [UInt8](repeating: 42, count: 79)] {
      var checksum = PCMChecksum()
      XCTAssertEqual(checksum.state[0], 0x67452301)
      for byte in bytes { checksum.append(byte) }
      let snapshot = checksum.digest()
      XCTAssertEqual(checksum.finish(), bytes.isEmpty ? empty : snapshot)
      XCTAssertEqual(checksum.state, .zero)
      XCTAssertEqual(checksum.length, 0)
      XCTAssertEqual(checksum.buffer, [])
    }
  }

  func testUnalignedFields() throws {
    let input = (0..<32).map { UInt8($0 * 8 + 7) }
    var reader = BitReader(input)
    var writer = BitWriter()
    for width in [1, 2, 5, 8, 10, 4, 32, 4, 2, 8, 64, 12] {
      try writer.put(reader.read(width), width)
    }
    XCTAssertEqual(writer.bytes, Array(input.prefix(19)))
    XCTAssertEqual(reader.bit, 152)
    XCTAssertEqual(CRC.frame(input.prefix(19)), 0x5e4c)
    for start in 0..<8 {
      for width in 1...64 {
        var r = BitReader(input)
        _ = try r.read(start)
        let bits = try r.read(width)
        var expected: UInt64 = 0
        for bit in start..<start + width {
          expected = expected << 1 | UInt64((input[bit / 8] >> (7 - bit % 8)) & 1)
        }
        XCTAssertEqual(bits, expected)
      }
    }
  }
  func testCodedFrameAndSampleNumbers() throws {
    let cases: [(UInt64, [UInt8])] = [
      (0, [0]), (0x7f, [0x7f]), (0x80, [0xc2, 0x80]), (0x7ff, [0xdf, 0xbf]),
      (0x800, [0xe0, 0xa0, 0x80]), (0xffff, [0xef, 0xbf, 0xbf]),
      (0x10000, [0xf0, 0x90, 0x80, 0x80]), (0x1fffff, [0xf7, 0xbf, 0xbf, 0xbf]),
      (0x200000, [0xf8, 0x88, 0x80, 0x80, 0x80]), (0x3ffffff, [0xfb, 0xbf, 0xbf, 0xbf, 0xbf]),
      (0x4000000, [0xfc, 0x84, 0x80, 0x80, 0x80, 0x80]),
      (0x7fffffff, [0xfd, 0xbf, 0xbf, 0xbf, 0xbf, 0xbf]),
      (0x80000000, [0xfe, 0x82, 0x80, 0x80, 0x80, 0x80, 0x80]),
      (0xfffffffff, [0xfe, 0xbf, 0xbf, 0xbf, 0xbf, 0xbf, 0xbf]),
    ]
    for (number, expected) in cases {
      var writer = BitWriter()
      writer.codedNumber(number)
      XCTAssertEqual(writer.bytes, expected)
      var reader = BitReader(expected)
      XCTAssertEqual(try reader.codedNumber(), number)
      XCTAssertEqual(reader.remaining, 0)
    }
  }

  func testRawWritesAndBufferGrowth() {
    var writer = BitWriter()
    let fields: [(UInt64, Int)] = [
      (1, 1), (1, 2), (10, 5), (0xf0, 8), (0x2aa, 10), (15, 4), (0xaaaaaaaa, 32),
      (0, 4), (3, 2), (0, 8), (0xaaaaaaaadeadbeef, 64), (0xace, 12),
    ]
    for (value, width) in fields { writer.put(value, width) }
    let pattern: [UInt8] = [
      0xaa, 0xf0, 0xaa, 0xbe, 0xaa, 0xaa, 0xaa, 0xa8, 0x30, 0x0a,
      0xaa, 0xaa, 0xaa, 0xad, 0xea, 0xdb, 0xee, 0xfa, 0xce,
    ]
    XCTAssertEqual(writer.bytes, pattern)
    writer.put(0x3d, 6)
    writer.align()
    XCTAssertEqual(writer.bytes, pattern + [0xf4])

    writer = BitWriter()
    writer.put(5, 4)
    let words = 8192
    for _ in 0..<words { writer.put(UInt32(0xaaaaaaaa), 32) }
    writer.align()
    XCTAssertEqual(writer.bytes, [0x5a] + Array(repeating: 0xaa, count: 4 * words - 1) + [0xa0])
  }

  func testReadCRCReset() throws {
    let input = (0..<32).map { UInt8($0 * 8 + 7) }
    XCTAssertEqual(CRC.frame(input.prefix(0), initial: 0xffff), 0xffff)
    XCTAssertEqual(CRC.frame(input.prefix(0)), 0)
    for (skip, fields, expected): (Int, [Int], UInt16) in [
      (16, [32], 0x7f6b), (8, [1, 2, 5, 8], 0x2272), (8, [1, 2, 5, 8, 32], 0x42bf),
    ] {
      var reader = BitReader(input)
      _ = try reader.read(skip)
      let start = reader.offset
      for width in fields { _ = try reader.read(width) }
      XCTAssertEqual(CRC.frame(input[start..<reader.offset]), expected)
    }
  }

  private func update8(_ crc: UInt8, _ byte: UInt8) -> UInt8 {
    var v = crc ^ byte
    for _ in 0..<8 { v = v << 1 ^ (v & 128 != 0 ? 7 : 0) }
    return v
  }

  private func update16(_ crc: UInt16, _ byte: UInt8) -> UInt16 {
    var v = crc ^ UInt16(byte) << 8
    for _ in 0..<8 { v = v << 1 ^ (v & 0x8000 != 0 ? 0x8005 : 0) }
    return v
  }

  private func crcInput() -> [UInt8] {
    var data: [UInt8] = [0]
    for i in 1..<32768 { data.append(update8(data.last!, UInt8(truncatingIfNeeded: i))) }
    return data
  }

  func testCRCPolynomials() {
    let data = crcInput()
    let allPrefixes = (Int(ProcessInfo.processInfo.environment["FLAC_SWIFT_TEST_LEVEL"] ?? "") ?? 0) >= 2
    var incremental: UInt16 = 0
    var c8: UInt8 = 0
    var c16: UInt16 = 0
    XCTAssertEqual(CRC.header([UInt8]()), 0)
    XCTAssertEqual(CRC.frame([UInt8]()), 0)
    for (i, b) in data.enumerated() {
      c8 = update8(c8, b)
      c16 = update16(c16, b)
      incremental = CRC.frame(data[i...i], initial: incremental)
      XCTAssertEqual(incremental, c16)
      if allPrefixes || i < 256 || i.nonzeroBitCount == 1 || i % 4096 == 4095 {
        XCTAssertEqual(CRC.header(data.prefix(i + 1)), c8)
        XCTAssertEqual(CRC.frame(data.prefix(i + 1)), c16)
      }
    }
  }
  func testWordCRCUpdates() {
    let data = crcInput()
    for wordSize in [4, 8] {
      // The release suite casts the fixture to native words and feeds each
      // word most-significant byte first.
      var bytes: [UInt8] = []
      for offset in stride(from: 0, to: data.count, by: wordSize) {
        let word = data[offset..<offset + wordSize]
        #if _endian(little)
          bytes.append(contentsOf: word.reversed())
        #else
          bytes.append(contentsOf: word)
        #endif
      }
      for words in 1...16 {
        let width = wordSize * words
        var crc: UInt16 = 0
        var expected: UInt16 = 0
        for start in stride(from: 0, through: bytes.count - width, by: width) {
          let chunk = bytes[start..<start + width]
          crc = CRC.frame(chunk, initial: crc)
          expected = chunk.reduce(expected, update16)
          XCTAssertEqual(crc, expected)
        }
        XCTAssertEqual(CRC.frame(bytes.prefix(0), initial: crc), expected)
      }
    }
  }

  func testMD5Accumulate() {
    var seed: UInt32 = 0x1234_5679
    let signal = (0..<8).map { _ in
      (0..<64).map { _ -> Int32 in
        seed = seed &* 1_103_515_245 &+ 12345
        return Int32(bitPattern: seed)
      }
    }
    let digests = [
      "c19a5beb578f26ebfb347cef04316d7d",
      "d47890d3a9174e76ca4d272098368b2e",
      "5a4bd6aca17084197c0dfb5ba97bcb54",
      "79d57a32060bfe46a3e7bac5f7486f50",
      "89accf91f18ceaab461274bc4e82be7d",
      "b917165bd81cc84e5a28fbba87747644",
      "ec6392ca4f6b9eb19fec3b2c1530fd2a",
      "054dfdb89d8aa2dd2647c6fb4f23676d",
      "ad05daf37aa194db0c6106b294396ca9",
      "8bcc414de9e3c261618a8b22c64eaca7",
      "8ace97c186aebc73888b355a3733f9cf",
      "6959e83829808021b1d2baf628d66a83",
      "614075ef22f10fa6086c88ff2c4e980b",
      "a0773a594abfd05ccce3b9832bf3df1a",
      "dbd7f1821360427c84e6cf30aba264f1",
      "4a9aad530574b11cb8d4ae7813f62a11",
      "ccca44c054e2c9ba9932c965f33e4434",
      "40386addde89103c8eecdf15534c2c92",
      "c8950a7c1730c0ac8e34db7976647c6e",
      "3f06118a8d80b54f8bb58eb3273e41e8",
      "61e4bdb1c02ff44c6e095abd90188b62",
      "47e76e3b1886601b0962c6c97c4c03b5",
      "7057bf67660fe30a6cd29766a2d2e479",
      "aa3fc7f57aa546f7eae3d51aa462befa",
      "7c8dd28cfd91bb776f0ef0391f39c4ac",
      "fbab183f1e1da577e05cea456f64a464",
      "e3ac3350c1b193fbca4b15cb2dcdd5ef",
      "10fb0283760de5d23bb14c783b73f71a",
      "657be592e21c953ed72f64a086ec1aed",
      "9d048fa4ea10ecb8a388e25d3ce2fb94",
      "5ad3d2756afaa742f3bf0ebc902af85f",
      "76e1e5f6e3440829ae7919eba857162a",
    ]
    for channels in 1...8 {
      let interleaved = (0..<64).flatMap { i in signal.prefix(channels).map { $0[i] } }
      for bytes in 1...4 {
        var checksum = PCMChecksum()
        checksum.append(interleaved, depth: bytes * 8)
        XCTAssertEqual(
          checksum.digest().map { String(format: "%02x", $0) }.joined(),
          digests[(channels - 1) * 4 + bytes - 1])
      }
    }
  }
}
