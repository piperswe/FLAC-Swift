import Foundation
import Ogg

private func makeFrame(_ pcm: [Int32], number: UInt64, format: PCMFormat, options: EncoderOptions)
  -> [UInt8]
{
  let channels = format.channels
  let depth = format.bitsPerSample
  let count = pcm.count / channels
  let planes: [[Int64]]
  if channels == 1 {
    planes = [pcm.map(Int64.init)]
  } else {
    planes = (0..<channels).map { c in
      stride(from: c, to: pcm.count, by: channels).map { Int64(pcm[$0]) }
    }
  }
  var frameOptions = options
  func sub(_ samples: [Int64], side: Bool = false) -> EncodedSubframe {
    EncodedSubframe(samples, width: depth + (side ? 1 : 0), streamDepth: depth, options: frameOptions)
  }
  var useIndependent = true
  var useMidSide = channels == 2 && options.midSide
  if useMidSide && options.looseMidSide {
    var sumLR: Int64 = 0
    var sumMS: Int64 = 0
    for i in 1..<count {
      let l = planes[0][i] - planes[0][i - 1]
      let r = planes[1][i] - planes[1][i - 1]
      sumLR += abs(l) + abs(r)
      sumMS += abs((l + r) >> 1) + abs(l - r)
    }
    useIndependent = sumLR < sumMS
    useMidSide = !useIndependent
  }
  var assignment = channels - 1
  var chosen: [EncodedSubframe] = []
  if useIndependent {
    for (channel, samples) in planes.enumerated() {
      // libFLAC applies this restriction before scoring the remaining stereo candidates.
      if options.limitMinimumBitrate && channel == channels - 1 && chosen.allSatisfy({ $0.type == 0 }) {
        frameOptions.allowConstant = false
      }
      chosen.append(sub(samples))
    }
  }
  if useMidSide {
    let mid = sub(zip(planes[0], planes[1]).map { ($0 + $1) >> 1 })
    let side = sub(zip(planes[0], planes[1]).map(-), side: true)
    if useIndependent {
      let l = chosen[0]
      let r = chosen[1]
      let variants = [(1, l, r), (8, l, side), (9, side, r), (10, mid, side)]
      let best = variants.min { $0.1.cost + $0.2.cost < $1.1.cost + $1.2.cost }!
      assignment = best.0
      chosen = [best.1, best.2]
    } else {
      chosen = [mid, side]
      assignment = 10
    }
  }
  let sizes = [0, 192, 576, 1152, 2304, 4608, 0, 0, 256, 512, 1024, 2048, 4096, 8192, 16384, 32768]
  let code = sizes.firstIndex(of: count) ?? (count <= 256 ? 6 : 7)
  let rates = [0, 88200, 176400, 192000, 8000, 16000, 22050, 24000, 32000, 44100, 48000, 96000]
  let rate = format.sampleRate
  var rateCode = rates.firstIndex(of: rate) ?? 0
  if rateCode == 0 {
    if rate <= 255000 && rate % 1000 == 0 {
      rateCode = 12
    } else if rate <= 655350 && rate % 10 == 0 {
      rateCode = 14
    } else if rate <= 65535 {
      rateCode = 13
    }
  }
  var w = BitWriter()
  w.put(0xfff8, 16)
  w.put(code, 4)
  w.put(rateCode, 4)
  w.put(assignment, 4)
  w.put([0, 8, 12, 0, 16, 20, 24, 32].firstIndex(of: depth) ?? 0, 3)
  w.put(0, 1)
  w.codedNumber(number)
  if code == 6 || code == 7 { w.put(count - 1, code == 6 ? 8 : 16) }
  if rateCode >= 12 {
    w.put(rateCode == 12 ? rate / 1000 : rateCode == 14 ? rate / 10 : rate, rateCode == 12 ? 8 : 16)
  }
  w.bytes.append(CRC.header(w.bytes))
  for subframe in chosen { subframe.write(&w) }
  w.align()
  w.put(CRC.frame(w.bytes), 16)
  return w.bytes
}

public enum FLACContainer: Sendable, Equatable {
  case native
  case ogg(serialNumber: UInt32)
}

private final class FrameBatch: @unchecked Sendable {
  private let lock = NSLock()
  private(set) var outputs: [[UInt8]]
  init(count: Int) { outputs = Array(repeating: [], count: count) }
  func store(_ bytes: [UInt8], at index: Int) {
    lock.lock()
    defer { lock.unlock() }
    outputs[index] = bytes
  }
}

/// Streaming encoder. Supply a rewrite callback for a seekable sink to finalize STREAMINFO.
public final class FLACEncoder {
  public let format: PCMFormat
  public let options: EncoderOptions
  public private(set) var verificationFailure:
    (
      absoluteSample: UInt64, frame: UInt32, channel: UInt32, sample: UInt32, expected: Int32,
      got: Int32
    )?
  private let container: FLACContainer
  private var blocks: [MetadataBlock]
  private let estimate: UInt64
  /// Frame being emitted to the write callback. Header writes have zero samples.
  @_spi(Native) public private(set) var writingFrame: UInt32 = 0
  @_spi(Native) public private(set) var writingSamples: UInt32 = 0
  public private(set) var finalStreamInfo: StreamInfo?
  private var nativeHeaderSize = 0
  /// Final byte counter used by the reference command-line compression ratio.
  package private(set) var progressBytes: UInt64 = 0
  private var frameOffset: UInt64 = 0
  private var nextSeekPoint = 0
  private var seekBlock: Int?
  private let write: ([UInt8]) throws -> Void
  private let rewrite: (([UInt8]) throws -> Void)?
  private var ogg: OggStreamEncoder?
  private var pending: [Int32] = []
  private var checksum = PCMChecksum()
  private var total: UInt64 = 0, number: UInt64 = 0
  private var minFrame = 0xffffff, maxFrame = 0
  private var ended = false

  public init(
    format: PCMFormat, options: EncoderOptions? = nil, container: FLACContainer = .native,
    metadata: [MetadataBlock] = [], estimatedSamples: UInt64 = 0,
    write: @escaping ([UInt8]) throws -> Void,
    rewriteHeader: (([UInt8]) throws -> Void)? = nil
  ) throws {
    estimate = estimatedSamples < (1 << 36) ? estimatedSamples : 0
    self.format = format
    self.options = try options ?? EncoderOptions()
    try self.options.validate()
    self.container = container
    self.write = write
    rewrite = rewriteHeader
    guard !metadata.contains(where: { $0.type == 0 }), metadata.filter({ $0.type == 4 }).count <= 1
    else {
      throw FLACError.invalid("encoder metadata")
    }
    let vendor = "reference libFLAC 1.5.0 20250211"
    let fields =
      metadata.compactMap { block -> [String]? in
        if case .comments(_, let fields) = block { return fields }
        return nil
      }.first ?? []
    let comment = MetadataBlock.comments(vendor: vendor, fields: fields)
    if container == .native && metadata.contains(where: { $0.type == 4 }) {
      blocks = metadata.map { $0.type == 4 ? comment : $0 }
    } else {
      blocks = [comment] + metadata.filter { $0.type != 4 }
    }
    if case .ogg = container { blocks.removeAll { $0.type == 3 } }
    seekBlock = blocks.firstIndex { $0.type == 3 }
    if let seekBlock, case .seekTable(let points) = blocks[seekBlock] {
      let valid = points.filter { $0.sample != UInt64.max }.map(\.sample)
      guard zip(valid, valid.dropFirst()).allSatisfy({ $0 < $1 }) else {
        throw FLACError.invalid("seek table ordering")
      }
    }
    if case .ogg(let serial) = container {
      guard blocks.count <= 65535 else { throw FLACError.invalid("Ogg metadata count") }
      ogg = OggStreamEncoder(serialNumber: serial)
    }
    try write(header(final: false, stream: ogg))
  }

  private func streamInfo(final: Bool) -> StreamInfo {
    StreamInfo(
      format: format, minimumBlockSize: options.blockSize, maximumBlockSize: options.blockSize,
      minimumFrameSize: final ? minFrame : 0, maximumFrameSize: final ? maxFrame : 0,
      totalSamples: final ? (total < (1 << 36) ? total : 0) : estimate,
      md5: final && options.computeMD5 ? checksum.finish() : .init(repeating: 0, count: 16))
  }

  private func header(final: Bool, stream: OggStreamEncoder?) throws -> [UInt8] {
    let info = finalStreamInfo ?? streamInfo(final: final)
    guard let stream else {
      let header = try encodeHeader(info: info, blocks: blocks)
      nativeHeaderSize = header.count
      return header
    }
    var output: [UInt8] = []
    let prefix: [UInt8] = [
      127, 70, 76, 65, 67, 1, 0, UInt8(blocks.count >> 8), UInt8(truncatingIfNeeded: blocks.count),
      102, 76, 97, 67,
    ]
    let first = try prefix + MetadataBlock.streamInfo(info).serialized(last: false)
    nativeHeaderSize = -9  // The first Ogg packet has a nine-byte mapping prefix.
    for packet in try [first]
      + blocks.enumerated().map({ try $0.element.serialized(last: $0.offset == blocks.count - 1) })
    {
      nativeHeaderSize += packet.count
      guard stream.submit(OggPacket(packet, granulePosition: 0)) else {
        throw FLACError.invalid("Ogg header")
      }
      while let page = stream.nextPage(force: true) { output += page.bytes }
    }
    return output
  }

  public func feed(interleaved samples: [Int32]) throws {
    guard !ended else { throw FLACError.finished }
    let limit = Int64(1) << (format.bitsPerSample - 1)
    guard samples.allSatisfy({ Int64($0) >= -limit && Int64($0) < limit }) else {
      throw FLACError.invalid("sample exceeds bit depth")
    }
    let size = options.blockSize * format.channels
    var offset = 0
    do {
      while offset < samples.count {
        let take = min(
          samples.count - offset, size * options.threads + format.channels - pending.count)
        pending.append(contentsOf: samples[offset..<offset + take])
        offset += take
        let count = min(options.threads, (pending.count - 1) / size)
        if count > 0 { try emit(blocks: count, size: size, last: false) }
      }
    } catch {
      ended = true
      throw error
    }
  }

  public func feed(planar channels: [[Int32]]) throws {
    guard channels.count == format.channels, let n = channels.first?.count,
      channels.allSatisfy({ $0.count == n })
    else {
      throw FLACError.invalid("planar channel lengths")
    }
    var samples: [Int32] = []
    samples.reserveCapacity(n * format.channels)
    for i in 0..<n { for channel in channels { samples.append(channel[i]) } }
    try feed(interleaved: samples)
  }

  private func emit(blocks count: Int, size: Int, last: Bool) throws {
    let inputs = (0..<count).map { Array(pending[$0 * size..<($0 + 1) * size]) }
    let batch = FrameBatch(count: count)
    let first = number
    let format = self.format
    let options = self.options
    guard first + UInt64(count) <= 1 << 31 else { throw FLACError.invalid("frame number overflow") }
    let encode: @Sendable (Int) -> Void = { i in
      batch.store(
        makeFrame(inputs[i], number: first + UInt64(i), format: format, options: options), at: i)
    }
    if count == 1 {
      encode(0)
    } else {
      DispatchQueue.concurrentPerform(iterations: count, execute: encode)
    }
    for (i, bytes) in batch.outputs.enumerated() {
      if options.verify {
        let decoded = try decodeFrame(bytes, at: 0, format: format).pcm.samples
        if let difference = zip(decoded, inputs[i]).enumerated().first(where: {
          $0.element.0 != $0.element.1
        }) {
          let n = difference.offset / format.channels
          verificationFailure = (
            total + UInt64(n), UInt32(number), UInt32(difference.offset % format.channels),
            UInt32(n), difference.element.1, difference.element.0
          )
          throw FLACError.checksum("encoder verify")
        }
        guard decoded.count == inputs[i].count else {
          throw FLACError.checksum("encoder sample count")
        }
      }
      if options.computeMD5 { checksum.append(inputs[i], depth: format.bitsPerSample) }
      let frameSamples = inputs[i].count / format.channels
      if let seekBlock, case .seekTable(var points) = blocks[seekBlock] {
        var updated = false
        while nextSeekPoint < points.count
          && points[nextSeekPoint].sample < total + UInt64(frameSamples)
        {
          points[nextSeekPoint] =
            updated
            ? SeekPoint(sample: .max, offset: 0, samples: 0)
            : SeekPoint(sample: total, offset: frameOffset, samples: UInt16(frameSamples))
          updated = true
          nextSeekPoint += 1
        }
        if updated { blocks[seekBlock] = .seekTable(points) }
      }
      writingFrame = UInt32(number)
      writingSamples = UInt32(frameSamples)
      frameOffset += UInt64(bytes.count)
      total += UInt64(frameSamples)
      number += 1
      minFrame = min(minFrame, bytes.count)
      maxFrame = max(maxFrame, bytes.count)
      if let ogg {
        let end = last && i == count - 1
        guard ogg.submit(OggPacket(bytes, granulePosition: Int64(total), isEnd: end)) else {
          throw FLACError.invalid("Ogg frame")
        }
        while let page = ogg.nextPage(force: end) {
          try write(page.bytes)
          progressBytes = UInt64(nativeHeaderSize + page.body.count) + frameOffset - UInt64(bytes.count)
        }
      } else {
        try write(bytes)
        progressBytes = UInt64(nativeHeaderSize) + frameOffset
      }
    }
    pending.removeFirst(count * size)
  }

  public func finish() throws {
    guard !ended else { throw FLACError.finished }
    ended = true
    guard pending.count % format.channels == 0 else {
      throw FLACError.invalid("incomplete interleaved sample")
    }
    if !pending.isEmpty { try emit(blocks: 1, size: pending.count, last: true) }
    if let seekBlock, case .seekTable(var points) = blocks[seekBlock] {
      for i in nextSeekPoint..<points.count {
        points[i] = SeekPoint(sample: .max, offset: 0, samples: 0)
      }
      blocks[seekBlock] = .seekTable(points.sorted { $0.sample < $1.sample })
    }
    finalStreamInfo = streamInfo(final: true)
    if let rewrite {
      let replacement = ogg.map { OggStreamEncoder(serialNumber: $0.serialNumber) }
      try rewrite(header(final: true, stream: replacement))
      if ogg != nil {
        // libFLAC reports a final write of the 51-byte Ogg STREAMINFO packet body.
        progressBytes = UInt64(nativeHeaderSize + 51) + frameOffset
      }
    }
  }

  /// Encode interleaved PCM and atomically replace the destination on success.
  public static func encode(
    _ samples: [Int32], format: PCMFormat, to file: URL, options: EncoderOptions? = nil,
    container: FLACContainer = .native, metadata: [MetadataBlock] = []
  ) throws {
    try replaceFile(at: file) { sink in
      let encoder = try FLACEncoder(
        format: format, options: options, container: container, metadata: metadata,
        write: { try sink.write(contentsOf: Data($0)) },
        rewriteHeader: {
          try sink.seek(toOffset: 0)
          try sink.write(contentsOf: Data($0))
        })
      try encoder.feed(interleaved: samples)
      try encoder.finish()
    }
  }

  public static func encode(
    _ samples: [Int32], format: PCMFormat, options: EncoderOptions? = nil,
    container: FLACContainer = .native, metadata: [MetadataBlock] = []
  ) throws -> [UInt8] {
    var bytes: [UInt8] = []
    let encoder = try FLACEncoder(
      format: format, options: options, container: container, metadata: metadata,
      write: { bytes += $0 }, rewriteHeader: { bytes.replaceSubrange(0..<$0.count, with: $0) })
    try encoder.feed(interleaved: samples)
    try encoder.finish()
    return bytes
  }
}
