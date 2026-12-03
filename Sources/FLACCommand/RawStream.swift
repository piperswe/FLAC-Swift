import FLAC
import FLACToolSupport
import Foundation

extension Command {
  func encodeOutput(
    format: PCMFormat, metadata: [MetadataBlock], sampleEstimate: Int, inputEstimate: UInt64,
    destination: String, feed: (FLACEncoder) throws -> Void
  ) throws {
    if sampleEstimate == 0 && verbosity == .normal {
      message("(No runtime statistics possible; please wait for encoding to finish...)\n")
    }
    if destination == "-", makeMD5 {
      if !quietErrors {
        FileHandle.standardError.write(
          Data("\(inputName): WARNING, cannot write back MD5 sum when encoding to stdout\n".utf8))
      }
      if warningsAsErrors { throw CommandError.reported }
    }
    let container = nextEncodingContainer()
    var written: UInt64 = 0
    try withOutput(destination) { sink, seekable in
      let rewrite: (([UInt8]) throws -> Void)? =
        seekable
        ? { bytes in
          try sink.seek(toOffset: 0)
          try sink.write(contentsOf: Data(bytes))
        } : nil
      let encoder = try FLACEncoder(
        format: format, options: encoderOptions(for: format),
        container: container, metadata: metadata,
        estimatedSamples: UInt64(sampleEstimate), write: { try sink.write(contentsOf: Data($0)) },
        rewriteHeader: rewrite)
      try feed(encoder)
      try encoder.finish()
      written = encoder.progressBytes
    }
    if sampleEstimate > 0 { encoded(bytes: written, inputBytes: inputEstimate) }
    if errorOnCompressionFail, sampleEstimate > 0, inputEstimate > 0, written >= inputEstimate {
      // A compression failure leaves a complete stream available to the caller.
      throw CommandError.compression(Double(written) / Double(inputEstimate))
    }
  }

  func outputSeekPoints(_ specifications: [String], samples: Int, rate: Int, destination: String)
    throws -> [SeekPoint]
  {
    let specs = specifications.isEmpty ? ["10s"] : specifications
    if destination == "-" {
      let real = specs.contains {
        $0 != "X" && (samples > 0 || (!$0.hasSuffix("s") && !$0.hasSuffix("x")))
      }
      if real {
        if !quietErrors {
          FileHandle.standardError.write(
            Data("\(inputName): WARNING, cannot write back seekpoints when encoding to stdout\n".utf8))
        }
        if warningsAsErrors {
          if !quietErrors { message("\(inputName): ERROR allocating memory for seek table\n") }
          throw CommandError.reported
        }
      }
      return try seekTemplate(specs.filter { $0 == "X" }, samples: samples, sampleRate: rate)
    }
    return try seekTemplate(specs, samples: samples, sampleRate: rate)
  }

  func encodingTags(mask: UInt32?, channels: Int, fromContainer: Bool) throws -> [String] {
    guard let mask else { return tags }
    if fromContainer && mask.nonzeroBitCount > channels {
      if !quietErrors {
        message(String(format: "%@: WARNING: WAVEFORMATEXTENSIBLE chunk: channel mask 0x%04X has extra bits for non-existant channels (#channels=%u)\n", inputName, mask, channels))
      }
      if warningsAsErrors { throw CommandError.reported }
    }
    let key = "WAVEFORMATEXTENSIBLE_CHANNEL_MASK="
    let field = key + String(format: "0x%04X", mask)
    var fields: [String] = []
    var replaced = false
    for tag in tags {
      if tag.uppercased().hasPrefix(key) {
        if !replaced { fields.append(field) }
        replaced = true
      } else {
        fields.append(tag)
      }
    }
    if !replaced { fields.append(field) }
    return fields
  }

  func paddingSize(samples: Int, rate: Int, existing: Int? = nil) -> Int? {
    guard padding >= 0 else { return nil }
    let size = explicitPadding ? padding : existing ?? (samples / rate < 20 * 60 ? 8192 : 65536)
    guard size > 0 else { return nil }
    return min(0xffffff, min(0xffffff, size) + (replayGain ? 190 : 0))
  }

  func encodeStream(
    input: FileHandle, byteCount: Int?, format: PCMFormat, little: Bool, signed: Bool,
    destination: String, containerHeaderSize: Int = 0, channelMask: UInt32? = nil
  ) throws {
    let frameSize = (format.bitsPerSample + 7) / 8 * format.channels
    let samples = (byteCount ?? 0) / frameSize
    var metadata: [MetadataBlock] = []
    if seektable && !ogg {
      let points = try outputSeekPoints(
        seekSpecifications, samples: samples, rate: format.sampleRate, destination: destination)
      if !points.isEmpty { metadata.append(.seekTable(points)) }
    }
    metadata.append(.comments(vendor: "", fields: try encodingTags(mask: channelMask, channels: format.channels, fromContainer: true)))
    metadata += pictures.map(MetadataBlock.picture)
    if let size = paddingSize(samples: samples, rate: format.sampleRate) { metadata.append(.padding(size)) }
    try encodeOutput(
      format: format, metadata: metadata, sampleEstimate: samples,
      inputEstimate: UInt64(samples * frameSize) + UInt64(containerHeaderSize),
      destination: destination
    ) { encoder in
      try feedRaw(
        encoder, input: input, byteCount: byteCount, format: format, little: little, signed: signed)
    }
  }

  func withOutput(_ destination: String, _ body: (FileHandle, Bool) throws -> Void) throws {
    inputFile?.willWrite(to: destination)
    if destination == "-" {
      try body(.standardOutput, false)
      return
    }
    let target = URL(fileURLWithPath: destination)
    let temporary = target.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
    try Data().write(to: temporary, options: .withoutOverwriting)
    defer { try? FileManager.default.removeItem(at: temporary) }
    let sink = try FileHandle(forWritingTo: temporary)
    do {
      try body(sink, true)
      try sink.close()
    } catch {
      try? sink.close()
      throw error
    }
    if force {
      guard rename(temporary.path, target.path) == 0 else {
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
      }
    } else {
      try FileManager.default.linkItem(at: temporary, to: target)
    }
  }

  private func feedRaw(
    _ encoder: FLACEncoder, input: FileHandle, byteCount: Int?, format: PCMFormat, little: Bool,
    signed: Bool
  ) throws {
    let frameSize = (format.bitsPerSample + 7) / 8 * format.channels
    var remaining = byteCount
    var carry = Data()
    while remaining != 0 {
      let size = min(65_536, remaining ?? 65_536)
      guard let chunk = try input.read(upToCount: size), !chunk.isEmpty else {
        if remaining != nil { throw FLACError.truncated }
        break
      }
      if let count = remaining { remaining = count - chunk.count }
      carry.append(chunk)
      let complete = carry.count - carry.count % frameSize
      if complete > 0 {
        let pcm = try readRaw(
          Array(carry.prefix(complete)), format: format, little: little, signed: signed)
        try encoder.feed(interleaved: pcm.samples)
        carry = Data(carry.suffix(carry.count - complete))
      }
    }
    guard carry.isEmpty else { throw FLACError.invalid("incomplete PCM frame") }
  }
}
