import Foundation
import Ogg

/// Feed bytes from a file, pipe, or network reader. A throwing callback terminates the stream.
public final class FLACDecoder {
  private let onFrame: (PCMFrame) throws -> Void
  private let onMetadata: (FLACMetadata) throws -> Void
  private let inspect: Bool
  /// Recoverable frame errors, in decoding order.
  public enum RecoveryIssue: Sendable, Equatable {
    case lostSync, badHeader, frameChecksum, unparseableStream, missingFrame
  }
  private let onRecovery: (RecoveryIssue) throws -> Void
  private var syncLossReported = false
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
  private var consumedBytes: UInt64 = 0
  private var headerless = false, seekingFirstFrame = false
  private var inferFixedSizePerFrame = false
  private var previousBlockSize: Int?
  private var ended = false
  public private(set) var metadata: FLACMetadata?

  public init(
    verifyMD5: Bool = true, verifyStreamInfo: Bool = true, inspectSubframes: Bool = false,
    recoverErrors: Bool = false, serialNumber: UInt32? = nil, followLinks: Bool = true,
    onRecovery: @escaping (RecoveryIssue) throws -> Void = { _ in },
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
    self.onRecovery = onRecovery
  }

  public func feed(_ bytes: [UInt8]) throws {
    guard !ended else { throw FLACError.finished }
    do {
      if let isOgg {
        if isOgg { try feedOgg(bytes) } else { try feedNative(bytes) }
      } else {
        probe += bytes
        guard probe.count >= 4 else { return }
        if probe.starts(with: "ID3".utf8) {
          guard probe.count >= 10 else { return }
          metadataBlockOffset = try leadingTagLength(probe) + 4
          guard probe.count >= metadataBlockOffset else { return }
        }
        let initial = probe
        probe.removeAll()
        isOgg = initial.starts(with: Array("OggS".utf8))
        if isOgg == true {
          packets = OggFLACPackets(serial: serial, followLinks: followLinks)
          try feedOgg(initial)
        } else {
          let marker = initial[(metadataBlockOffset - 4)..<metadataBlockOffset]
          headerless = !marker.elementsEqual("fLaC".utf8)
          if headerless && metadataBlockOffset > 4 { throw FLACError.invalid("FLAC marker after ID3v2") }
          seekingFirstFrame = headerless
          try feedNative(initial)
        }
      }
    } catch {
      ended = true
      throw error
    }
  }

  /// Process complete native frames already buffered when an input callback stops supplying bytes.
  @_spi(Native) public func drainCompleteFrames() throws {
    guard !ended, isOgg == false else { return }
    retrySize = 0
    try feedNative([])
  }

  private func lostSync() throws {
    recovered = true
    if !syncLossReported {
      syncLossReported = true
      try onRecovery(.lostSync)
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
      if seekingFirstFrame || recover {
        // Only enter the frame parser at a 15-bit sync code. A final 0xff
        // in this chunk may be the first byte of the next frame.
        let start = offset
        while offset < pending.count {
          if pending[offset] == 0xff,
            offset + 1 == pending.count || pending[offset + 1] & 0xfe == 0xf8
          { break }
          offset += 1
        }
        if offset != start { try lostSync() }
        if offset == pending.count || (!final && offset + 1 == pending.count) { break }
      }
      let decoded: DecodedFrame
      do {
        decoded = try decodeFrame(pending, at: offset, format: info?.format, inspect: inspect)
      } catch FLACError.truncated where !final { break } catch let error as FLACError where seekingFirstFrame || recover {
        switch error {
        case .invalid("frame sync"), .truncated: try lostSync()
        case .checksum("header CRC-8"), .invalid("frame header"), .invalid("frame number"),
             .invalid("frame number continuation"), .invalid("overlong frame number"):
          try onRecovery(.badHeader)
        case .checksum("frame CRC-16"): try onRecovery(.frameChecksum)
        default: try onRecovery(.unparseableStream)
        }
        recovered = true
        offset += 1
        continue
      }
      if seekingFirstFrame {
        inferFixedSizePerFrame = !decoded.variableBlock && decoded.number != 0
        frameNumber = decoded.variableBlock ? 0 : decoded.number
        sampleNumber = decoded.variableBlock ? decoded.number : decoded.number * UInt64(decoded.pcm.sampleCount)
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
      let variable =
        decoded.variableBlock || (info != nil && info?.minimumBlockSize != info?.maximumBlockSize)
      if decoded.number != (variable ? sampleNumber : frameNumber) {
        guard recover, let info else { throw FLACError.invalid("discontinuous frame number") }
        let target = variable ? decoded.number : decoded.number * UInt64(info.maximumBlockSize)
        guard target >= sampleNumber else {
          offset = decoded.end
          continue
        }
        if previousBlockSize != nil && !syncLossReported { try onRecovery(.missingFrame) }
        if verifyStreamInfo {
          try fillGap(until: target, format: decoded.pcm.format, info: info)
        } else if let size = previousBlockSize {
          // libFLAC caps inserted silence at five seconds or fifty blocks.
          let maximum = UInt64(min(5 * decoded.pcm.format.sampleRate, 50 * size))
          try fillGap(until: sampleNumber + min(maximum, target - sampleNumber), format: decoded.pcm.format, info: info)
        }
        sampleNumber = target
        frameNumber = variable ? frameNumber : decoded.number
        recovered = true
      }
      previousBlockSize = decoded.pcm.sampleCount
      syncLossReported = false
      if verifyMD5 { checksum.append(decoded.pcm.samples, depth: decoded.pcm.format.bitsPerSample) }
      var pcm = decoded.pcm
      pcm.encodedByteOffset = consumedBytes + UInt64(offset)
      // Without STREAMINFO or frame zero, libFLAC estimates each fixed frame's
      // sample number using that frame's own block size, including a short tail.
      pcm.firstSampleNumber = inferFixedSizePerFrame ? decoded.number * UInt64(pcm.sampleCount) : sampleNumber
      sampleNumber += UInt64(pcm.sampleCount)
      frameNumber += 1
      try onFrame(pcm)
      offset = decoded.end
    }
    if offset > 0 {
      pending.removeFirst(offset)
      consumedBytes += UInt64(offset)
    }
    deferRetry()
  }

  private func fillGap(until target: UInt64, format: PCMFormat, info: StreamInfo) throws {
    guard !verifyStreamInfo || info.totalSamples == 0 || target <= info.totalSamples,
      target - sampleNumber <= UInt64(info.maximumBlockSize) * 10000
    else { throw FLACError.invalid("unreasonable gap") }
    while sampleNumber < target {
      let n = Int(min(target - sampleNumber, UInt64(info.maximumBlockSize)))
      try onFrame(
        PCMFrame(
          format: format, samples: Array(repeating: 0, count: n * format.channels),
          channelAssignment: format.channels - 1, encodedByteCount: 0, firstSampleNumber: sampleNumber))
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
    if verifyStreamInfo && recover && recovered && sampleNumber < info.totalSamples {
      try fillGap(until: info.totalSamples, format: info.format, info: info)
    }
    guard !verifyStreamInfo || info.totalSamples == 0 || sampleNumber == info.totalSamples else {
      throw FLACError.invalid("total sample count")
    }
    if verifyMD5 && !recovered && info.md5.contains(where: { $0 != 0 })
      && checksum.finish() != info.md5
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
        consumedBytes = 0
        recovered = false
        syncLossReported = false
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
    try file.readChunks { bytes in
      try decoder.feed(Array(bytes))
    }
    try decoder.finish()
  }
}
