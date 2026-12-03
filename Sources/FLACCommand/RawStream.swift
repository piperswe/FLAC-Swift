import FLAC
import FLACToolSupport
import Foundation

extension Command {
  func encodeStream(
    input: FileHandle, byteCount: Int?, format: PCMFormat, little: Bool, signed: Bool,
    destination: String
  ) throws {
    try withOutput(destination) { sink, seekable in
      try encodeRaw(
        input: input, byteCount: byteCount, format: format, little: little, signed: signed,
        sink: sink, seekable: seekable)
    }
  }

  func withOutput(_ destination: String, _ body: (FileHandle, Bool) throws -> Void) throws {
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

  private func encodeRaw(
    input: FileHandle, byteCount: Int?, format: PCMFormat, little: Bool, signed: Bool,
    sink: FileHandle, seekable: Bool
  ) throws {
    let frameSize = (format.bitsPerSample + 7) / 8 * format.channels
    var metadata: [MetadataBlock] = []
    if seektable && !ogg, let byteCount, byteCount >= frameSize {
      let points = try seekTemplate(
        seekSpecifications.isEmpty ? ["10s"] : seekSpecifications,
        samples: byteCount / frameSize, sampleRate: format.sampleRate)
      metadata.append(.seekTable(points))
    }
    metadata.append(.comments(vendor: "", fields: tags))
    metadata += pictures.map(MetadataBlock.picture)
    if padding >= 0 { metadata.append(.padding(padding)) }
    let rewrite: (([UInt8]) throws -> Void)? =
      seekable
      ? { bytes in
        try sink.seek(toOffset: 0)
        try sink.write(contentsOf: Data(bytes))
      } : nil
    let encoder = try FLACEncoder(
      format: format, options: encoderOptions(for: format),
      container: ogg ? .ogg(serialNumber: serial) : .native, metadata: metadata,
      write: { try sink.write(contentsOf: Data($0)) }, rewriteHeader: rewrite)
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
    try encoder.finish()
  }
}
