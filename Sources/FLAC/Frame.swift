// Frame and subframe coding from the FLAC bitstream specification.
public struct FLACSubframe: Sendable, Equatable {
  public enum Coding: Sendable, Equatable { case constant, verbatim, fixed, lpc }
  public let coding: Coding
  public let wastedBits, sampleBits: Int
  /// Constant or verbatim signal, or the warm-up samples of a predictor.
  public internal(set) var values: [Int64] = []
  public internal(set) var coefficients: [Int32] = []
  public internal(set) var precision = 0, shift = 0, riceMethod = 0, partitionOrder = 0
  public internal(set) var riceParameters: [UInt32] = [], rawBits: [UInt32] = []
  public internal(set) var residual: [Int32] = []
}

public struct PCMFrame: Sendable, Equatable {
  public let format: PCMFormat
  public let samples: [Int32]
  public let channelAssignment: Int
  public let encodedByteCount: Int
  /// Offset from the start of the native FLAC link. Synthesized silence has no encoded offset.
  public internal(set) var encodedByteOffset: UInt64? = nil
  /// Sample number reported by the frame header, estimated by libFLAC rules for headerless input.
  public internal(set) var firstSampleNumber: UInt64 = 0
  public internal(set) var subframes: [FLACSubframe] = []
  public internal(set) var headerCRC: UInt8 = 0
  public internal(set) var frameCRC: UInt16 = 0
  public var sampleCount: Int { samples.count / format.channels }
  public var channels: [[Int32]] {
    (0..<format.channels).map { c in
      stride(from: c, to: samples.count, by: format.channels).map { samples[$0] }
    }
  }
}

struct DecodedFrame {
  let pcm: PCMFrame
  let end: Int
  let number: UInt64
  let variableBlock: Bool
}

private let fixedCoefficients: [[Int64]] = [[], [1], [2, -1], [3, -3, 1], [4, -6, 4, -1]]

private func residuals(
  _ r: inout BitReader, count: Int, order: Int, description: inout FLACSubframe?
) throws -> [Int64] {
  let method = try r.integer(2)
  guard method <= 1 else { throw FLACError.invalid("residual coding method") }
  let partitionOrder = try r.integer(4)
  let partitions = 1 << partitionOrder
  description?.riceMethod = method
  description?.partitionOrder = partitionOrder
  let size = count / partitions
  guard size * partitions == count, size >= order else {
    throw FLACError.invalid("Rice partition size")
  }
  let width = 4 + method
  var values: [Int64] = []
  values.reserveCapacity(count - order)
  for p in 0..<partitions {
    let parameter = try r.integer(width)
    description?.riceParameters.append(UInt32(parameter))
    let length = size - (p == 0 ? order : 0)
    if parameter == (1 << width) - 1 {
      let bits = try r.integer(5)
      description?.rawBits.append(UInt32(bits))
      for _ in 0..<length { values.append(bits == 0 ? 0 : try r.signed(bits)) }
    } else {
      description?.rawBits.append(0)
      for _ in 0..<length {
        let quotient = try r.unary()
        guard quotient <= UInt64(UInt32.max) >> parameter else {
          throw FLACError.invalid("Rice quotient")
        }
        let folded = try quotient << parameter | r.read(parameter)
        values.append(Int64(folded >> 1) ^ -Int64(folded & 1))
      }
    }
  }
  description?.residual = values.map { Int32(truncatingIfNeeded: $0) }
  return values
}

private func subframe(
  _ r: inout BitReader, count: Int, width: Int, inspect: Bool, descriptions: inout [FLACSubframe]
) throws -> [Int64] {
  guard try r.read(1) == 0 else { throw FLACError.invalid("subframe padding") }
  let type = try r.integer(6)
  let wasted = try r.read(1) == 0 ? 0 : Int(try r.unary()) + 1
  let depth = width - wasted
  guard depth > 0 else { throw FLACError.invalid("wasted sample bits") }
  var description =
    inspect
    ? FLACSubframe(
      coding: type == 0 ? .constant : type == 1 ? .verbatim : type < 32 ? .fixed : .lpc,
      wastedBits: wasted, sampleBits: depth) : nil
  var samples: [Int64] = []
  samples.reserveCapacity(count)
  switch type {
  case 0: samples = Array(repeating: try r.signed(depth), count: count)
  case 1:
    guard r.remaining >= count * depth else { throw FLACError.truncated }
    for _ in 0..<count { samples.append(try r.signed(depth)) }
  case 8...12, 32...63:
    let order = type < 32 ? type - 8 : type - 31
    guard order <= count else { throw FLACError.invalid("predictor order") }
    for _ in 0..<order { samples.append(try r.signed(depth)) }
    description?.values = samples
    var coefficients: [Int64]
    var shift = 0
    if type < 32 {
      coefficients = fixedCoefficients[order]
    } else {
      let precision = try r.integer(4) + 1
      guard precision != 16 else { throw FLACError.invalid("LPC precision") }
      shift = Int(try r.signed(5))
      guard shift >= 0 else { throw FLACError.invalid("LPC shift") }
      description?.precision = precision
      description?.shift = shift
      coefficients = []
      for _ in 0..<order { coefficients.append(try r.signed(precision)) }
      description?.coefficients = coefficients.map { Int32($0) }
    }
    let limit = Int64(1) << (depth - 1)
    for residual in try residuals(&r, count: count, order: order, description: &description) {
      var sum: Int64 = 0
      for (k, coefficient) in coefficients.enumerated() {
        sum += coefficient * samples[samples.count - k - 1]
      }
      let sample = (sum >> shift) + residual
      guard sample >= -limit, sample < limit else { throw FLACError.invalid("predictor overflow") }
      samples.append(sample)
    }
  default: throw FLACError.invalid("reserved subframe")
  }
  if var description {
    if type < 2 { description.values = type == 0 ? [samples[0]] : samples }
    descriptions.append(description)
  }
  if wasted > 0 { for i in samples.indices { samples[i] <<= wasted } }
  return samples
}

func decodeFrame(_ bytes: [UInt8], at start: Int, format: PCMFormat?, inspect: Bool = false) throws
  -> DecodedFrame
{
  var r = BitReader(bytes, at: start)
  guard try r.read(15) == 0x7ffc else { throw FLACError.invalid("frame sync") }
  let variable = try r.read(1) == 1
  let blockCode = try r.integer(4)
  let rateCode = try r.integer(4)
  let assignment = try r.integer(4)
  let bitsCode = try r.integer(3)
  guard try r.read(1) == 0, assignment <= 10, bitsCode != 3 else {
    throw FLACError.invalid("frame header")
  }
  let number = try r.codedNumber()
  guard number < (UInt64(1) << (variable ? 36 : 31)) else {
    throw FLACError.invalid("frame number range")
  }
  let count: Int
  switch blockCode {
  case 0: throw FLACError.invalid("reserved block size")
  case 1: count = 192
  case 2...5: count = 576 << (blockCode - 2)
  case 6: count = try r.integer(8) + 1
  case 7: count = try r.integer(16) + 1
  default: count = 256 << (blockCode - 8)
  }
  let rate: Int
  switch rateCode {
  case 12: rate = try r.integer(8) * 1000
  case 13: rate = try r.integer(16)
  case 14: rate = try r.integer(16) * 10
  case 15: throw FLACError.invalid("reserved sample rate")
  default:
    rate =
      [
        format?.sampleRate ?? 0, 88200, 176400, 192000, 8000, 16000, 22050, 24000, 32000, 44100,
        48000, 96000,
      ][rateCode]
  }
  let depth = [format?.bitsPerSample ?? 0, 8, 12, 0, 16, 20, 24, 32][bitsCode]
  let channels = assignment < 8 ? assignment + 1 : 2
  guard count <= 65535 else { throw FLACError.invalid("block size") }
  let frameFormat = try PCMFormat(sampleRate: rate, channels: channels, bitsPerSample: depth)
  let headerCRC = CRC.header(bytes[start..<r.offset])
  guard try r.read(8) == UInt64(headerCRC) else { throw FLACError.checksum("header CRC-8") }
  var planes: [[Int64]] = []
  var descriptions: [FLACSubframe] = []
  for c in 0..<channels {
    let side = assignment == 9 ? c == 0 : (assignment == 8 || assignment == 10) && c == 1
    planes.append(
      try subframe(
        &r, count: count, width: depth + (side ? 1 : 0), inspect: inspect,
        descriptions: &descriptions))
  }
  let pad = (8 - (r.bit & 7)) & 7
  guard try r.read(pad) == 0 else { throw FLACError.invalid("frame padding") }
  let frameCRC = CRC.frame(bytes[start..<r.offset])
  guard try r.read(16) == UInt64(frameCRC) else { throw FLACError.checksum("frame CRC-16") }
  var pcm: [Int32] = []
  let limit = Int64(1) << (depth - 1)
  func append(_ value: Int64) throws {
    guard value >= -limit, value < limit else { throw FLACError.invalid("channel decorrelation") }
    pcm.append(Int32(value))
  }
  switch assignment {
  case 0:
    // The subframe reader has already checked every independent sample against its width.
    pcm = planes[0].map { Int32(truncatingIfNeeded: $0) }
  case 1...7:
    pcm = Array(repeating: 0, count: count * channels)
    for (channel, plane) in planes.enumerated() {
      var index = channel
      for value in plane {
        pcm[index] = Int32(truncatingIfNeeded: value)
        index += channels
      }
    }
  default:
    pcm.reserveCapacity(count * channels)
    let first = planes[0]
    let second = planes[1]
    for i in 0..<count {
      switch assignment {
      case 8:
        try append(first[i])
        try append(first[i] - second[i])
      case 9:
        try append(first[i] + second[i])
        try append(second[i])
      default:
        let left = first[i] + ((second[i] + 1) >> 1)
        try append(left)
        try append(left - second[i])
      }
    }
  }
  return DecodedFrame(
    pcm: PCMFrame(
      format: frameFormat, samples: pcm, channelAssignment: assignment,
      encodedByteCount: r.offset - start, subframes: descriptions, headerCRC: headerCRC,
      frameCRC: frameCRC), end: r.offset, number: number, variableBlock: variable)
}
