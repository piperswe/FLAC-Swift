import Foundation
import Ogg

/// Feed bytes from a file, pipe, or network reader. A throwing callback terminates the stream.
public final class FLACDecoder {
  private let onFrame: (PCMFrame) throws -> Void
  private let onMetadata: (FLACMetadata) throws -> Void
  private let inspect: Bool
  private let recover: Bool
  private var recovered = false
  private let verifyStreamInfo: Bool
  private let verifyMD5: Bool
  private let onLinkEnd: (UInt64) throws -> Void
  private let followLinks: Bool
  private let serial: UInt32?
  private var pending: [UInt8] = []
  private var probe: [UInt8] = []
  private var isOgg: Bool?
  private var packets: OggFLACPackets?
  private var checksum = PCMChecksum()
  private var sampleNumber: UInt64 = 0, frameNumber: UInt64 = 0
  private var retrySize = 0
  private var metadataBlockOffset = 4
  private var headerless = false, seekingFirstFrame = false
  private var previousBlockSize: Int?
  private var ended = false
  public private(set) var metadata: FLACMetadata?

  public init(
    verifyMD5: Bool = true, verifyStreamInfo: Bool = true, inspectSubframes: Bool = false,
    recoverErrors: Bool = false, serialNumber: UInt32? = nil, followLinks: Bool = true,
    onLinkEnd: @escaping (UInt64) throws -> Void = { _ in },
    onMetadata: @escaping (FLACMetadata) throws -> Void = { _ in },
    onFrame: @escaping (PCMFrame) throws -> Void
  ) {
    self.followLinks = followLinks
    self.inspect = inspectSubframes
    self.onFrame = onFrame
    self.onMetadata = onMetadata
    self.verifyMD5 = verifyMD5
    self.verifyStreamInfo = verifyStreamInfo
    self.onLinkEnd = onLinkEnd
    self.serial = serialNumber
    self.recover = recoverErrors
  }

  public func feed(_ bytes: [UInt8]) throws {
    guard !ended else { throw FLACError.finished }
    do {
      if let isOgg {
        if isOgg { try feedOgg(bytes) } else { try feedNative(bytes) }
      } else {
        probe += bytes
        guard probe.count >= 4 else { return }
        let initial = probe
        probe.removeAll()
        isOgg = initial.starts(with: Array("OggS".utf8))
        if isOgg == true {
          packets = OggFLACPackets(serial: serial, followLinks: followLinks)
          try feedOgg(initial)
        } else {
          headerless = !initial.starts(with: [102, 76, 97, 67])
          seekingFirstFrame = headerless
          try feedNative(initial)
        }
      }
    } catch {
      ended = true
      throw error
    }
  }

  private func feedNative(_ bytes: [UInt8], final: Bool = false) throws {
    pending += bytes
    guard final || pending.count >= retrySize else { return }
    var offset = 0
    if metadata == nil && !headerless {
      // Metadata lengths give the exact next boundary, including the final
      // header byte. A metadata-only reader may never provide an audio frame.
      while true {
        let start = metadataBlockOffset
        guard pending.count - start >= 4 else {
          if final { throw FLACError.truncated }
          retrySize = start + 4
          return
        }
        let length = Int(pending[start + 1]) << 16 | Int(pending[start + 2]) << 8 | Int(pending[start + 3])
        let next = start + 4 + length
        guard pending.count >= next else {
          if final { throw FLACError.truncated }
          retrySize = next
          return
        }
        if pending[start] & 0x80 != 0 { break }
        metadataBlockOffset = next
      }
      let parsed = try FLACMetadata(pending)
      metadata = parsed
      offset = parsed.audioOffset
      try onMetadata(parsed)
    }
    let info = metadata?.streamInfo
    while offset < pending.count {
      if (seekingFirstFrame || recover) && pending[offset] != 255 {
        recovered = true
        offset += 1
        continue
      }
      let decoded: DecodedFrame
      do {
        decoded = try decodeFrame(pending, at: offset, format: info?.format, inspect: inspect)
      } catch FLACError.truncated where !final { break } catch  where seekingFirstFrame || recover {
        recovered = true
        offset += 1
        continue
      }
      if seekingFirstFrame {
        frameNumber = decoded.variableBlock ? 0 : decoded.number
        sampleNumber = decoded.variableBlock ? decoded.number : 0
        seekingFirstFrame = false
      }
      if let info, verifyStreamInfo {
        guard frameNumber != 0 || decoded.pcm.format == info.format,
          decoded.pcm.sampleCount <= info.maximumBlockSize,
          previousBlockSize.map({ $0 >= info.minimumBlockSize }) ?? true,
          decoded.pcm.format != info.format || info.maximumFrameSize == 0
            || decoded.end - offset <= info.maximumFrameSize
        else {
          throw FLACError.invalid("frame outside STREAMINFO bounds")
        }
      }
      previousBlockSize = decoded.pcm.sampleCount
      let variable =
        decoded.variableBlock || (info != nil && info?.minimumBlockSize != info?.maximumBlockSize)
      if decoded.number != (variable ? sampleNumber : frameNumber) {
        guard recover, let info else { throw FLACError.invalid("discontinuous frame number") }
        let target = variable ? decoded.number : decoded.number * UInt64(info.maximumBlockSize)
        guard target >= sampleNumber else {
          offset = decoded.end
          continue
        }
        try fillGap(until: target, format: decoded.pcm.format, info: info)
        frameNumber = variable ? frameNumber : decoded.number
        recovered = true
      }
      if verifyMD5 { checksum.append(decoded.pcm.samples, depth: decoded.pcm.format.bitsPerSample) }
      sampleNumber += UInt64(decoded.pcm.sampleCount)
      frameNumber += 1
      try onFrame(decoded.pcm)
      offset = decoded.end
    }
    if offset > 0 { pending.removeFirst(offset) }
    deferRetry()
  }

  private func fillGap(until target: UInt64, format: PCMFormat, info: StreamInfo) throws {
    guard info.totalSamples == 0 || target <= info.totalSamples,
      target - sampleNumber <= UInt64(info.maximumBlockSize) * 10000
    else { throw FLACError.invalid("unreasonable gap") }
    while sampleNumber < target {
      let n = Int(min(target - sampleNumber, UInt64(info.maximumBlockSize)))
      try onFrame(
        PCMFrame(
          format: format, samples: Array(repeating: 0, count: n * format.channels),
          channelAssignment: format.channels - 1, encodedByteCount: 0))
      sampleNumber += UInt64(n)
    }
  }

  private func deferRetry() {
    retrySize = pending.isEmpty ? 0 : pending.count + min(4096, max(1, pending.count))
  }

  private func finishLink() throws {
    try feedNative([], final: true)
    if headerless && !seekingFirstFrame { return }
    guard let info = metadata?.streamInfo else { throw FLACError.truncated }
    if recover && recovered && sampleNumber < info.totalSamples {
      try fillGap(until: info.totalSamples, format: info.format, info: info)
    }
    guard info.totalSamples == 0 || sampleNumber == info.totalSamples else {
      throw FLACError.invalid("total sample count")
    }
    if verifyMD5 && !recovered && info.md5.contains(where: { $0 != 0 })
      && checksum.digest() != info.md5
    {
      throw FLACError.checksum("STREAMINFO MD5")
    }
  }

  private func feedOgg(_ bytes: [UInt8]) throws {
    try packets?.feed(
      bytes,
      begin: {
        metadata = nil
        metadataBlockOffset = 4
        recovered = false
        previousBlockSize = nil
        sampleNumber = 0
        frameNumber = 0
        retrySize = 0
        checksum = PCMChecksum()
      }, packet: { try feedNative($0) },
      pageEnd: { _, end in
        if end {
          try finishLink()
          try onLinkEnd(sampleNumber)
        }
      })
  }

  public func finish() throws {
    guard !ended else { throw FLACError.finished }
    ended = true
    if isOgg == true {
      if try packets?.finish(acceptEmptyLink: {
        sampleNumber == 0 && pending.isEmpty && metadata?.streamInfo.totalSamples == 0
      }) == true { try finishLink(); try onLinkEnd(0) }
    } else {
      try finishLink()
    }
  }

  public static func decode(_ bytes: [UInt8]) throws -> [PCMFrame] {
    var frames: [PCMFrame] = []
    let decoder = FLACDecoder { frames.append($0) }
    try decoder.feed(bytes)
    try decoder.finish()
    return frames
  }

  public static func decode(file: URL, serialNumber: UInt32? = nil, followLinks: Bool = true, onFrame: @escaping (PCMFrame) throws -> Void) throws {
    let file = try FileHandle(forReadingFrom: file)
    defer { try? file.close() }
    let decoder = FLACDecoder(serialNumber: serialNumber, followLinks: followLinks, onFrame: onFrame)
    while let bytes = try file.read(upToCount: 65536), !bytes.isEmpty {
      try decoder.feed(Array(bytes))
    }
    try decoder.finish()
  }
}

/// Random sample access to native FLAC or chained Ogg FLAC. Ogg page granules index each link.
public struct FLACReader {
  private struct Link {
    let bytes: [UInt8]
    let header: FLACMetadata
    let count: UInt64?
    let points: [SeekPoint]
  }
  private let links: [Link]
  public var metadata: FLACMetadata { links[0].header }
  public var linkMetadata: [FLACMetadata] { links.map(\.header) }

  public init(_ bytes: [UInt8]) throws {
    if !bytes.starts(with: Array("OggS".utf8)) {
      let header = try FLACMetadata(bytes)
      let points =
        header.blocks.compactMap { block -> [SeekPoint]? in
          if case .seekTable(let points) = block { return points }
          return nil
        }.first ?? []
      links = [Link(bytes: bytes, header: header, count: nil, points: points)]
      return
    }
    var found: [Link] = []
    var native: [UInt8] = []
    var positions: [(UInt64, Int)] = []
    let packets = OggFLACPackets()
    try packets.feed(
      bytes,
      begin: {
        native.removeAll(keepingCapacity: true)
        positions.removeAll(keepingCapacity: true)
      }, packet: { native += $0 },
      pageEnd: { granule, end in
        if end {
          guard granule >= 0 else { throw FLACError.invalid("Ogg end granule") }
          let header = try FLACMetadata(native)
          let points = positions.compactMap { sample, byte -> SeekPoint? in
            guard byte >= header.audioOffset else { return nil }
            return SeekPoint(sample: sample, offset: UInt64(byte - header.audioOffset), samples: 0)
          }
          found.append(Link(bytes: native, header: header, count: UInt64(granule), points: points))
        } else if granule >= 0 {
          positions.append((UInt64(granule), native.count))
        }
      })
    _ = try packets.finish {
      let header = try FLACMetadata(native)
      guard header.audioOffset == native.count, header.streamInfo.totalSamples == 0 else { return false }
      found.append(Link(bytes: native, header: header, count: 0, points: []))
      return true
    }
    links = found
  }
  public init(file: URL) throws {
    try self.init(Array(Data(contentsOf: file, options: .mappedIfSafe)))
  }

  public func read(from sample: UInt64, count: Int) throws -> [Int32] {
    guard count >= 0 else { throw FLACError.invalid("sample count") }
    var remaining = count
    var skip = sample
    var result: [Int32] = []
    for link in links {
      if remaining == 0 { break }
      if let length = link.count, skip >= length {
        skip -= length
        continue
      }
      let header = link.header
      let point = link.points.last {
        $0.sample != .max && $0.sample <= skip
          && $0.offset < UInt64(link.bytes.count - header.audioOffset)
      }
      var position = point?.sample ?? 0
      var offset = header.audioOffset + Int(point?.offset ?? 0)
      while remaining > 0, offset < link.bytes.count {
        let frame = try decodeFrame(link.bytes, at: offset, format: header.streamInfo.format)
        let end = position + UInt64(frame.pcm.sampleCount)
        if end > skip {
          guard frame.pcm.format == header.streamInfo.format else {
            throw FLACError.unsupported("seeking across PCM format changes in one link")
          }
          let start = Int(max(position, skip) - position)
          let take = min(remaining, frame.pcm.sampleCount - start)
          let channels = frame.pcm.format.channels
          result += frame.pcm.samples[(start * channels)..<((start + take) * channels)]
          remaining -= take
        }
        offset = frame.end
        position = end
      }
      skip = 0
    }
    return result
  }
}
