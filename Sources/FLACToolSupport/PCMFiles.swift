// PCM container I/O for the FLAC command-line tools. See COPYING.GPL.
import FLAC
import Foundation

public struct PCMAudio {
  public let format: PCMFormat
  public let samples: [Int32]
  public let channelMask: UInt32?
  /// ReplayGain can fill the low bits of a PCM container with dither.
  public let storageAligned: Bool
  public init(format: PCMFormat, samples: [Int32], storageAligned: Bool = false, channelMask: UInt32? = nil) {
    self.channelMask = channelMask
    self.storageAligned = storageAligned
    self.format = format
    self.samples = samples
  }
}

private func integer<B: RandomAccessCollection>(_ bytes: B, _ offset: Int, _ n: Int, little: Bool)
  throws -> UInt64 where B.Element == UInt8, B.Index == Int
{
  guard offset >= 0, n <= bytes.count - offset else { throw FLACError.truncated }
  var value: UInt64 = 0
  for i in 0..<n { value |= UInt64(bytes[offset + i]) << (8 * (little ? i : n - 1 - i)) }
  return value
}
private func packed<T: BinaryInteger>(_ value: T, _ n: Int, little: Bool) -> [UInt8] {
  (0..<n).map { UInt8(truncatingIfNeeded: value >> (8 * (little ? $0 : n - 1 - $0))) }
}

public func readRaw(_ bytes: [UInt8], format: PCMFormat, little: Bool, signed: Bool) throws
  -> PCMAudio
{
  let width = (format.bitsPerSample + 7) / 8
  guard bytes.count % (width * format.channels) == 0 else {
    throw FLACError.invalid("incomplete PCM frame")
  }
  let padding = width * 8 - format.bitsPerSample
  let samples: [Int32] = bytes.withUnsafeBytes { buffer in
    switch width {
    case 1:
      let sign: UInt8 = signed ? 0 : 0x80
      return buffer.map { Int32(Int8(bitPattern: $0 ^ sign)) >> padding }
    case 2:
      let sign: UInt16 = signed ? 0 : 0x8000
      return stride(from: 0, to: bytes.count, by: 2).map { at in
        let word = buffer.loadUnaligned(fromByteOffset: at, as: UInt16.self)
        let value = little ? UInt16(littleEndian: word) : UInt16(bigEndian: word)
        return Int32(Int16(bitPattern: value ^ sign)) >> padding
      }
    case 3:
      let sign: UInt32 = signed ? 0 : 0x80000000
      return stride(from: 0, to: bytes.count, by: 3).map { at in
        let low = UInt32(buffer[at + (little ? 0 : 2)])
        let middle = UInt32(buffer[at + 1])
        let high = UInt32(buffer[at + (little ? 2 : 0)])
        return Int32(bitPattern: (high << 24 | middle << 16 | low << 8) ^ sign) >> (8 + padding)
      }
    default:
      let sign: UInt32 = signed ? 0 : 0x80000000
      return stride(from: 0, to: bytes.count, by: 4).map { at in
        let word = buffer.loadUnaligned(fromByteOffset: at, as: UInt32.self)
        let value = little ? UInt32(littleEndian: word) : UInt32(bigEndian: word)
        return Int32(bitPattern: value ^ sign) >> padding
      }
    }
  }
  return PCMAudio(format: format, samples: samples)
}
public func writeRaw(_ audio: PCMAudio, little: Bool, signed: Bool) -> [UInt8] {
  let depth = audio.format.bitsPerSample
  let width = (depth + 7) / 8
  var bytes: [UInt8] = []
  bytes.reserveCapacity(width * audio.samples.count)
  for sample in audio.samples {
    var raw = UInt32(bitPattern: sample) << (audio.storageAligned ? 0 : width * 8 - depth)
    if !signed { raw ^= 1 << (width * 8 - 1) }
    for i in 0..<width {
      bytes.append(UInt8(truncatingIfNeeded: raw >> (8 * (little ? i : width - 1 - i))))
    }
  }
  return bytes
}

private let wave64RiffTail: [UInt8] = [
  0x2e, 0x91, 0xcf, 0x11, 0xa5, 0xd6, 0x28, 0xdb, 0x04, 0xc1, 0, 0,
]
private let wave64Tail: [UInt8] = [
  0xf3, 0xac, 0xd3, 0x11, 0x8c, 0xd1, 0, 0xc0, 0x4f, 0x8e, 0xdb, 0x8a,
]
private let pcmGUID: [UInt8] = [1, 0, 0, 0, 0, 0, 16, 0, 128, 0, 0, 170, 0, 56, 155, 113]

public struct PCMFileRegion {
  public let format: PCMFormat
  public let little, signed: Bool
  public let channelMask: UInt32?
  public let range: Range<Int>
}

public func readPCMFile(_ bytes: [UInt8], ignoreChunkSizes: Bool = false) throws -> PCMAudio {
  let region = try pcmRegion(bytes, ignoreChunkSizes: ignoreChunkSizes)
  let pcm = try readRaw(
    Array(bytes[region.range]), format: region.format, little: region.little, signed: region.signed)
  return PCMAudio(format: region.format, samples: pcm.samples, channelMask: region.channelMask)
}

public func pcmRegion<B: RandomAccessCollection>(_ bytes: B, ignoreChunkSizes: Bool = false) throws -> PCMFileRegion
where B.Element == UInt8, B.Index == Int {
  guard bytes.startIndex == 0 else { throw FLACError.invalid("PCM input offset") }
  func id(_ at: Int) -> String { String(decoding: bytes.dropFirst(at).prefix(4), as: UTF8.self) }
  let aiff = id(0) == "FORM"
  let w64 = id(0) == "riff"
  let rf64 = id(0) == "RF64"
  guard
    aiff
      ? ["AIFF", "AIFC"].contains(id(8))
      : w64
        ? id(24) == "wave" && bytes[4..<16].elementsEqual(wave64RiffTail)
        : (id(0) == "RIFF" || rf64) && id(8) == "WAVE"
  else { throw FLACError.unsupported("PCM container") }
  var p = w64 ? 40 : 12
  var format: PCMFormat?
  var little = !aiff
  var channelMask: UInt32?
  var dataSize: UInt64?
  while p < bytes.count {
    let name = id(p)
    let header = w64 ? 24 : 8
    var length = try integer(bytes, p + (w64 ? 16 : 4), w64 ? 8 : 4, little: !aiff)
    if w64 {
      guard length >= 24 else { throw FLACError.invalid("Wave64 chunk") }
      length -= 24
    }
    p += header
    if rf64 && name == "data" && length == 0xffff_ffff, let dataSize { length = dataSize }
    if ignoreChunkSizes && (name == "data" || name == "SSND") { length = UInt64(bytes.count - p) }
    guard length <= bytes.count - p else { throw FLACError.truncated }
    let n = Int(length)
    func field(_ offset: Int, _ size: Int) throws -> UInt64 {
      guard offset + size <= n else { throw FLACError.truncated }
      return try integer(bytes, p + offset, size, little: !aiff)
    }
    switch name {
    case "ds64": dataSize = try field(8, 8)
    case "fmt ":
      let tag = try field(0, 2)
      let channels = Int(try field(2, 2))
      let rate = Int(try field(4, 4))
      let storage = Int(try field(14, 2))
      var bits = storage
      if tag == 65534 {
        guard n >= 40, bytes[(p + 24)..<(p + 40)].elementsEqual(pcmGUID) else {
          throw FLACError.unsupported("WAVE subtype")
        }
        bits = Int(try field(18, 2))
        let mask = UInt32(try field(20, 4))
        channelMask = mask == 0 ? nil : mask
      } else if tag != 1 {
        throw FLACError.unsupported("WAVE encoding")
      }
      guard (bits + 7) / 8 == (storage + 7) / 8 else {
        throw FLACError.unsupported("PCM container width")
      }
      format = try PCMFormat(sampleRate: rate, channels: channels, bitsPerSample: bits)
    case "COMM":
      let exponent = Int(try field(8, 2)) - 16383
      let rate = Double(try field(10, 8)) * pow(2, Double(exponent - 63))
      guard rate > 0, rate <= 1_048_575, rate == rate.rounded() else {
        throw FLACError.invalid("AIFF sample rate")
      }
      format = try PCMFormat(
        sampleRate: Int(rate), channels: Int(field(0, 2)), bitsPerSample: Int(field(6, 2)))
      if id(8) == "AIFC" {
        guard n >= 22, ["sowt", "NONE", "twos"].contains(id(p + 18)) else {
          throw FLACError.unsupported("AIFC encoding")
        }
        little = id(p + 18) == "sowt"
      }
    case "data", "SSND":
      guard let format else { throw FLACError.invalid("missing PCM format") }
      let start = name == "SSND" ? try Int(field(0, 4)) + 8 : 0
      guard start <= n else { throw FLACError.truncated }
      return PCMFileRegion(
        format: format, little: little, signed: aiff || format.bitsPerSample > 8, channelMask: channelMask,
        range: (p + start)..<(p + n))
    default: break
    }
    let alignment = w64 ? 8 : 2
    p += n + (alignment - n % alignment) % alignment
  }
  throw FLACError.invalid("missing PCM payload")
}

/// PCM file header for sequential output. A nil sample count uses the release tool's unknown sizes.
public func pcmFileHeader(
  format f: PCMFormat, kind: String, samples count: UInt64?, channelMap: Bool = true,
  waveExtensible: Bool? = nil, channelMask: UInt32? = nil
) throws -> [UInt8] {
  let aiff = ["aif", "aiff", "aifc", "sowt"].contains(kind)
  let w64 = kind == "w64"
  let rf64 = kind == "rf64"
  guard ["wav", "wave", "aif", "aiff", "aifc", "sowt", "w64", "rf64"].contains(kind) else {
    throw FLACError.unsupported("output container")
  }
  let samples = count ?? 0
  let bytesPerSample = (f.bitsPerSample + 7) / 8
  let (size, overflow) = samples.multipliedReportingOverflow(by: UInt64(f.channels * bytesPerSample))
  guard !overflow, size <= UInt64.max - 256 else { throw FLACError.invalid("PCM size") }
  let alignment: UInt64 = w64 ? 8 : 2
  let aligned = (size + alignment - 1) / alignment * alignment
  func containerSize(_ overhead: Int) throws -> UInt64 {
    let total = aligned + UInt64(overhead)
    guard w64 || rf64 || total < 0xfffffff4 else { throw FLACError.invalid("PCM container size limit") }
    return count == nil ? 0 : total
  }
  if aiff {
    var comm =
      packed(f.channels, 2, little: false) + packed(samples, 4, little: false)
      + packed(f.bitsPerSample, 2, little: false)
    let exponent = Int.bitWidth - 1 - f.sampleRate.leadingZeroBitCount
    comm += packed(exponent + 16383, 2, little: false)
    comm += packed(UInt64(f.sampleRate) << (63 - exponent), 8, little: false)
    if kind == "aifc" || kind == "sowt" {
      comm += Array((kind == "sowt" ? "sowt" : "NONE").utf8) + [0, 0]
    }
    var header = Array("FORM".utf8) + packed(try containerSize(28 + comm.count), 4, little: false)
    header += Array((kind == "aifc" || kind == "sowt" ? "AIFC" : "AIFF").utf8)
    header += Array("COMM".utf8) + packed(comm.count, 4, little: false) + comm
    header += Array("SSND".utf8) + packed(size + 8, 4, little: false) + Array(repeating: 0, count: 8)
    return header
  }
  let masks: [UInt32] = [0, 4, 3, 7, 0x33, 0x607, 0x60f, 0x70f, 0x63f]
  let mask = channelMask ?? (channelMap ? masks[f.channels] : 0)
  let ext = waveExtensible ?? (f.channels > 2 || ![8, 16].contains(f.bitsPerSample) || ![0, 3, 4].contains(mask))
  var fmt = packed(ext ? 65534 : 1, 2, little: true) + packed(f.channels, 2, little: true)
  fmt +=
    packed(f.sampleRate, 4, little: true)
    + packed(f.sampleRate * bytesPerSample * f.channels, 4, little: true)
  fmt +=
    packed(bytesPerSample * f.channels, 2, little: true)
    + packed(bytesPerSample * 8, 2, little: true)
  if ext {
    fmt +=
      packed(22, 2, little: true) + packed(f.bitsPerSample, 2, little: true)
      + packed(mask, 4, little: true) + pcmGUID
  }
  if w64 {
    var header = Array("riff".utf8) + wave64RiffTail + packed(try containerSize(88 + fmt.count), 8, little: true)
    header += Array("wave".utf8) + wave64Tail + Array("fmt ".utf8) + wave64Tail
    header += packed(24 + fmt.count, 8, little: true) + fmt
    header += Array("data".utf8) + wave64Tail + packed(24 + size, 8, little: true)
    return header
  }
  let riffSize = try containerSize(20 + fmt.count + (rf64 ? 36 : 0))
  var header = Array((rf64 ? "RF64" : "RIFF").utf8)
  header += packed(rf64 ? UInt64(UInt32.max) : riffSize, 4, little: true) + Array("WAVE".utf8)
  if rf64 {
    header += Array("ds64".utf8) + packed(28, 4, little: true)
    header += packed(riffSize, 8, little: true) + packed(size, 8, little: true)
    header += packed(samples, 8, little: true) + [0, 0, 0, 0]
  }
  header += Array("fmt ".utf8) + packed(fmt.count, 4, little: true) + fmt
  header += Array("data".utf8) + packed(rf64 ? UInt64(UInt32.max) : size, 4, little: true)
  return header
}

public func writePCMFile(
  _ audio: PCMAudio, kind: String, channelMap: Bool = true, waveExtensible: Bool? = nil,
  channelMask: UInt32? = nil
) throws -> [UInt8] {
  let aiff = ["aif", "aiff", "aifc", "sowt"].contains(kind)
  var result = try pcmFileHeader(
    format: audio.format, kind: kind, samples: UInt64(audio.samples.count / audio.format.channels),
    channelMap: channelMap, waveExtensible: waveExtensible, channelMask: channelMask ?? audio.channelMask)
  let data = writeRaw(audio, little: !aiff || kind == "sowt", signed: aiff || audio.format.bitsPerSample > 8)
  result += data
  let alignment = kind == "w64" ? 8 : 2
  result += Array(repeating: 0, count: (alignment - data.count % alignment) % alignment)
  return result
}

/// Store IFF chunks in the application blocks used by the reference flac tool.
public func foreignMetadata(_ bytes: [UInt8]) throws -> [MetadataBlock] {
  func name(_ i: Int) -> String { String(decoding: bytes.dropFirst(i).prefix(4), as: UTF8.self) }
  let aiff = name(0) == "FORM"
  let w64 = name(0) == "riff"
  let rf64 = name(0) == "RF64"
  guard aiff || w64 || rf64 || name(0) == "RIFF" else {
    throw FLACError.unsupported("foreign metadata container")
  }
  let id: UInt32 = aiff ? 0x6169_6666 : w64 ? 0x7736_3420 : 0x7269_6666
  let prefix = w64 ? 40 : 12
  let header = w64 ? 24 : 8
  let alignment = w64 ? 8 : 2
  guard bytes.count >= prefix else { throw FLACError.truncated }
  var result: [MetadataBlock] = [.application(id: id, data: Array(bytes.prefix(prefix)))]
  var offset = prefix
  var rfSize: UInt64?
  while offset < bytes.count {
    let chunk = name(offset)
    var length = try integer(bytes, offset + (w64 ? 16 : 4), w64 ? 8 : 4, little: !aiff)
    if w64 {
      guard length >= 24 else { throw FLACError.invalid("Wave64 length") }
      length -= 24
    }
    if rf64 && chunk == "data" && length == 0xffff_ffff, let rfSize { length = rfSize }
    let payload = offset + header
    guard payload <= bytes.count, length <= bytes.count - payload else { throw FLACError.truncated }
    let end = payload + Int(length)
    let aligned = min(bytes.count, end + (alignment - Int(length) % alignment) % alignment)
    var keep = aligned
    if chunk == "data" { keep = payload }
    if chunk == "SSND" { keep = try payload + 8 + Int(integer(bytes, payload, 4, little: false)) }
    if chunk == "ds64" { rfSize = try integer(bytes, payload + 8, 8, little: true) }
    guard keep <= aligned, keep - offset <= 0xfffffb else {
      throw FLACError.invalid("foreign chunk length")
    }
    result.append(.application(id: id, data: Array(bytes[offset..<keep])))
    offset = aligned
  }
  return result
}

public func restoreForeignMetadata(_ blocks: [MetadataBlock], audio: PCMAudio) throws -> (
  kind: String, bytes: [UInt8]
) {
  let ids: [UInt32] = [0x6169_6666, 0x7269_6666, 0x7736_3420]
  let foreign = blocks.compactMap { b -> (UInt32, [UInt8])? in
    if case .application(let id, let data) = b, ids.contains(id) { return (id, data) }
    return nil
  }
  guard let first = foreign.first else { throw FLACError.invalid("missing foreign metadata") }
  let aiff = first.0 == ids[0]
  let w64 = first.0 == ids[2]
  let alignment = w64 ? 8 : 2
  let kind =
    aiff
    ? (first.1.suffix(4).elementsEqual("AIFC".utf8) ? "aifc" : "aiff")
    : w64 ? "w64" : first.1.starts(with: "RF64".utf8) ? "rf64" : "wav"
  var little = !aiff
  var wroteSamples = false
  var output = first.1
  for (id, chunk) in foreign.dropFirst() {
    guard id == first.0, chunk.count >= (w64 ? 24 : 8) else {
      throw FLACError.invalid("foreign chunk")
    }
    output += chunk
    if kind == "aifc" && chunk.starts(with: "COMM".utf8) {
      little = chunk.dropFirst(26).prefix(4).elementsEqual("sowt".utf8)
    }
    if chunk.starts(with: (aiff ? "SSND" : "data").utf8) {
      guard !wroteSamples else { throw FLACError.invalid("duplicate foreign audio chunk") }
      let raw = writeRaw(audio, little: little, signed: aiff || audio.format.bitsPerSample > 8)
      output += raw
      output += Array(repeating: 0, count: (alignment - output.count % alignment) % alignment)
      wroteSamples = true
    }
  }
  guard wroteSamples else { throw FLACError.invalid("missing foreign audio chunk") }
  return (kind, output)
}
