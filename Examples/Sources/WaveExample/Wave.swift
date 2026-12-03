// Canonical 16-bit stereo WAVE used by the upstream file examples. See COPYING.Xiph.
import FLAC
import Foundation

#if canImport(Darwin)
  import Darwin
#else
  import Glibc
#endif

public struct StereoWave {
  public let format: PCMFormat
  public let samples: UInt64

  public init(info: StreamInfo) throws {
    guard info.format.channels == 2, info.format.bitsPerSample == 16, info.totalSamples > 0,
      info.totalSamples <= UInt64((UInt32.max - 36) / 4)
    else {
      throw FLACError.unsupported("expected 16-bit stereo with a known WAVE-sized sample count")
    }
    format = info.format
    samples = info.totalSamples
  }

  public init(header: Data) throws {
    guard header.count == 44, header.prefix(4).elementsEqual("RIFF".utf8),
      header[8..<24].elementsEqual(Array("WAVEfmt ".utf8) + [16, 0, 0, 0, 1, 0, 2, 0]),
      header[32..<40].elementsEqual([4, 0, 16, 0] + Array("data".utf8))
    else {
      throw FLACError.invalid("expected a canonical 16-bit stereo WAVE header")
    }
    func word(_ offset: Int) -> UInt32 {
      header[offset..<offset + 4].reversed().reduce(0) { $0 << 8 | UInt32($1) }
    }
    let size = word(40)
    guard size % 4 == 0 else { throw FLACError.invalid("incomplete stereo sample") }
    samples = UInt64(size / 4)
    format = try PCMFormat(sampleRate: Int(word(24)), channels: 2, bitsPerSample: 16)
  }

  public var header: Data {
    var bytes = Data("RIFF".utf8)
    func word(_ value: UInt32) {
      withUnsafeBytes(of: value.littleEndian) { bytes.append(contentsOf: $0) }
    }
    let size = UInt32(samples * 4)
    word(size + 36)
    bytes.append(contentsOf: "WAVEfmt ".utf8)
    word(16)
    bytes.append(contentsOf: [1, 0, 2, 0])
    word(UInt32(format.sampleRate))
    word(UInt32(format.sampleRate) * 4)
    bytes.append(contentsOf: [4, 0, 16, 0])
    bytes.append(contentsOf: "data".utf8)
    word(size)
    return bytes
  }
}

public func withOutput(_ url: URL, write: (FileHandle) throws -> Void) throws {
  let temp = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
  try Data().write(to: temp, options: .withoutOverwriting)
  defer { try? FileManager.default.removeItem(at: temp) }
  let output = try FileHandle(forWritingTo: temp)
  do {
    try write(output)
    try output.close()
  } catch {
    try? output.close()
    throw error
  }
  guard rename(temp.path, url.path) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
}

public func runFileExample(usage: String, _ body: (FileHandle, URL) throws -> Void) {
  do {
    guard CommandLine.arguments.count == 3 else { throw FLACError.invalid(usage) }
    let input = try FileHandle(forReadingFrom: URL(fileURLWithPath: CommandLine.arguments[1]))
    defer { try? input.close() }
    try body(input, URL(fileURLWithPath: CommandLine.arguments[2]))
  } catch {
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    exit(1)
  }
}
