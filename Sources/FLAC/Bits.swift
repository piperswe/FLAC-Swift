// FLAC format primitives. See COPYING.Xiph.
public enum FLACError: Error, Equatable, Sendable {
  case truncated
  case invalid(String)
  case unsupported(String)
  case checksum(String)
  case finished
}

struct BitReader {
  let bytes: [UInt8]
  var bit: Int
  init(_ bytes: [UInt8], at offset: Int = 0) {
    self.bytes = bytes
    bit = offset * 8
  }
  var offset: Int { bit / 8 }
  var remaining: Int { bytes.count * 8 - bit }
  mutating func read(_ width: Int) throws -> UInt64 {
    guard width <= remaining else { throw FLACError.truncated }
    var left = width
    var result: UInt64 = 0
    while left > 0 {
      let available = 8 - (bit & 7)
      let take = min(left, available)
      let fragment = bytes[offset] >> (available - take)
      result = result << take | (UInt64(fragment) & ((1 << take) - 1))
      left -= take
      bit += take
    }
    return result
  }
  mutating func integer(_ width: Int) throws -> Int {
    guard let value = Int(exactly: try read(width)) else {
      throw FLACError.invalid("integer exceeds platform range")
    }
    return value
  }
  mutating func signed(_ width: Int) throws -> Int64 {
    Int64(bitPattern: try read(width) << (64 - width)) >> (64 - width)
  }
  mutating func unary() throws -> UInt64 {
    var zeros: UInt64 = 0
    while remaining > 0 {
      let available = 8 - (bit & 7)
      let z = min(available, (bytes[offset] << (bit & 7)).leadingZeroBitCount)
      zeros += UInt64(z)
      bit += z
      if z < available {
        bit += 1
        return zeros
      }
    }
    throw FLACError.truncated
  }
  mutating func octets(_ count: Int) throws -> [UInt8] {
    guard count >= 0, count <= remaining / 8, bit & 7 == 0 else { throw FLACError.truncated }
    let start = offset
    bit += count * 8
    return Array(bytes[start..<offset])
  }
  mutating func codedNumber() throws -> UInt64 {
    let first = UInt8(try read(8))
    if first < 128 { return UInt64(first) }
    let length = (~first).leadingZeroBitCount
    guard (2...7).contains(length) else { throw FLACError.invalid("frame number") }
    var number = UInt64(first & (0x7f >> length))
    for _ in 1..<length {
      let next = try read(8)
      guard next >> 6 == 2 else { throw FLACError.invalid("frame number continuation") }
      number = number << 6 | next & 63
    }
    let minimum = length == 2 ? 128 : UInt64(1) << (5 * length - 4)
    guard number >= minimum else { throw FLACError.invalid("overlong frame number") }
    return number
  }
}

struct BitWriter {
  var bytes: [UInt8] = []
  private var partial: UInt8 = 0
  private var used = 0
  mutating func put<T: BinaryInteger>(_ value: T, _ width: Int) {
    let bits = UInt64(truncatingIfNeeded: value)
    var left = width
    while left > 0 {
      let take = min(8 - used, left)
      partial |=
        (UInt8(truncatingIfNeeded: bits >> (left - take)) & UInt8(255 >> (8 - take)))
        << (8 - used - take)
      left -= take
      used += take
      if used == 8 {
        bytes.append(partial)
        partial = 0
        used = 0
      }
    }
  }
  mutating func align() {
    if used > 0 {
      bytes.append(partial)
      partial = 0
      used = 0
    }
  }
  mutating func codedNumber(_ value: UInt64) {
    if value < 128 {
      put(value, 8)
      return
    }
    let length = (2...7).first { value < (UInt64(1) << (5 * $0 + 1)) } ?? 7
    put((UInt64(255) << (8 - length)) | value >> (6 * (length - 1)), 8)
    for index in (0..<(length - 1)).reversed() {
      put(0x80 | (value >> (index * 6) & 63), 8)
    }
  }
}

enum CRC {
  private static let eight: [UInt8] = (0..<256).map { index in
    var v = UInt8(index)
    for _ in 0..<8 { v = v << 1 ^ (v & 128 == 0 ? 0 : 7) }
    return v
  }
  private static let sixteen: [UInt16] = (0..<256).map { index in
    var v = UInt16(index) << 8
    for _ in 0..<8 { v = v << 1 ^ (v & 0x8000 == 0 ? 0 : 0x8005) }
    return v
  }
  static func header<S: Sequence>(_ bytes: S) -> UInt8 where S.Element == UInt8 {
    bytes.reduce(0) { eight[Int($0 ^ $1)] }
  }
  static func frame<S: Sequence>(_ bytes: S, initial: UInt16 = 0) -> UInt16 where S.Element == UInt8 {
    bytes.reduce(initial) { $0 << 8 ^ sixteen[Int($0 >> 8) ^ Int($1)] }
  }
}
