// MD5 is the PCM integrity checksum specified in STREAMINFO.
@_spi(Native) public struct PCMChecksum {
  public init() {}
  private(set) var state: SIMD4<UInt32> = [0x6745_2301, 0xefcd_ab89, 0x98ba_dcfe, 0x1032_5476]
  private(set) var buffer: [UInt8] = []
  private(set) var length: UInt64 = 0
  private static let shifts = [7, 12, 17, 22, 5, 9, 14, 20, 4, 11, 16, 23, 6, 10, 15, 21]
  private static let constants: [UInt32] = [
    0xd76a_a478, 0xe8c7_b756, 0x2420_70db, 0xc1bd_ceee, 0xf57c_0faf, 0x4787_c62a, 0xa830_4613,
    0xfd46_9501,
    0x6980_98d8, 0x8b44_f7af, 0xffff_5bb1, 0x895c_d7be, 0x6b90_1122, 0xfd98_7193, 0xa679_438e,
    0x49b4_0821,
    0xf61e_2562, 0xc040_b340, 0x265e_5a51, 0xe9b6_c7aa, 0xd62f_105d, 0x0244_1453, 0xd8a1_e681,
    0xe7d3_fbc8,
    0x21e1_cde6, 0xc337_07d6, 0xf4d5_0d87, 0x455a_14ed, 0xa9e3_e905, 0xfcef_a3f8, 0x676f_02d9,
    0x8d2a_4c8a,
    0xfffa_3942, 0x8771_f681, 0x6d9d_6122, 0xfde5_380c, 0xa4be_ea44, 0x4bde_cfa9, 0xf6bb_4b60,
    0xbebf_bc70,
    0x289b_7ec6, 0xeaa1_27fa, 0xd4ef_3085, 0x0488_1d05, 0xd9d4_d039, 0xe6db_99e5, 0x1fa2_7cf8,
    0xc4ac_5665,
    0xf429_2244, 0x432a_ff97, 0xab94_23a7, 0xfc93_a039, 0x655b_59c3, 0x8f0c_cc92, 0xffef_f47d,
    0x8584_5dd1,
    0x6fa8_7e4f, 0xfe2c_e6e0, 0xa301_4314, 0x4e08_11a1, 0xf753_7e82, 0xbd3a_f235, 0x2ad7_d2bb,
    0xeb86_d391,
  ]
  mutating func append(_ byte: UInt8) {
    length &+= 1
    buffer.append(byte)
    if buffer.count == 64 {
      buffer.withUnsafeBytes { Self.transform($0, state: &state) }
      buffer.removeAll(keepingCapacity: true)
    }
  }
  public mutating func append(_ samples: [Int32], depth: Int) {
    let width = (depth + 7) / 8
    #if _endian(little)
      if width == 4 {
        samples.withUnsafeBytes { append($0) }
        return
      }
    #endif
    withUnsafeTemporaryAllocation(of: UInt8.self, capacity: 4096) { scratch in
      let capacity = scratch.count / width
      var start = 0
      while start < samples.count {
        let end = min(start + capacity, samples.count)
        var index = 0
        for sample in samples[start..<end] {
          scratch[index] = UInt8(truncatingIfNeeded: sample)
          if width >= 2 { scratch[index + 1] = UInt8(truncatingIfNeeded: sample >> 8) }
          if width >= 3 { scratch[index + 2] = UInt8(truncatingIfNeeded: sample >> 16) }
          if width == 4 { scratch[index + 3] = UInt8(truncatingIfNeeded: sample >> 24) }
          index += width
        }
        append(UnsafeRawBufferPointer(start: scratch.baseAddress, count: index))
        start = end
      }
    }
  }

  private mutating func append(_ bytes: UnsafeRawBufferPointer) {
    length &+= UInt64(bytes.count)
    var offset = 0
    if !buffer.isEmpty {
      offset = min(64 - buffer.count, bytes.count)
      buffer.append(contentsOf: bytes.prefix(offset))
      guard buffer.count == 64 else { return }
      buffer.withUnsafeBytes { Self.transform($0, state: &state) }
      buffer.removeAll(keepingCapacity: true)
    }
    while bytes.count - offset >= 64 {
      Self.transform(UnsafeRawBufferPointer(rebasing: bytes[offset..<offset + 64]), state: &state)
      offset += 64
    }
    buffer.append(contentsOf: bytes.dropFirst(offset))
  }
  public func digest() -> [UInt8] {
    var copy = self
    return copy.finish()
  }

  mutating func finish() -> [UInt8] {
    let bits = length &* 8
    append(128)
    while buffer.count != 56 { append(0) }
    for i in 0..<8 { append(UInt8(truncatingIfNeeded: bits >> (8 * i))) }
    let digest = (0..<4).flatMap { i in
      (0..<4).map { UInt8(truncatingIfNeeded: state[i] >> (8 * $0)) }
    }
    state = .zero
    length = 0
    buffer = []
    return digest
  }
  private static func transform(_ block: UnsafeRawBufferPointer, state: inout SIMD4<UInt32>) {
    let words = block.loadUnaligned(as: SIMD16<UInt32>.self)
    var a = state[0]
    var b = state[1]
    var c = state[2]
    var d = state[3]
    for i in 0..<64 {
      let f: UInt32
      let g: Int
      switch i / 16 {
      case 0:
        f = (b & c) | (~b & d)
        g = i
      case 1:
        f = (d & b) | (~d & c)
        g = (5 * i + 1) % 16
      case 2:
        f = b ^ c ^ d
        g = (3 * i + 5) % 16
      default:
        f = c ^ (b | ~d)
        g = (7 * i) % 16
      }
      let n = a &+ f &+ Self.constants[i] &+ UInt32(littleEndian: words[g])
      let shift = Self.shifts[i / 16 * 4 + i % 4]
      (a, b, c, d) = (d, b &+ (n << shift | n >> (32 - shift)), b, c)
    }
    state[0] &+= a
    state[1] &+= b
    state[2] &+= c
    state[3] &+= d
  }
}
