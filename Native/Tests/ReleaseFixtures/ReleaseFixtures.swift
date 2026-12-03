// Fixtures produced by the original FLAC 1.5.0 test_libFLAC and test_libFLAC++.
import Foundation

public enum ReleaseFixtures {
  public static func file(_ name: String) throws -> URL {
    guard
      let url = Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures")
    else {
      throw CocoaError(.fileNoSuchFile)
    }
    return url
  }

  public static func blocks(_ name: String) throws -> [[UInt8]] {
    let bytes = Array(try Data(contentsOf: file(name)))
    var result: [[UInt8]] = []
    var offset = 0
    while offset < bytes.count {
      guard bytes.count - offset >= 4 else { throw CocoaError(.fileReadCorruptFile) }
      let length =
        Int(bytes[offset + 1]) << 16 | Int(bytes[offset + 2]) << 8 | Int(bytes[offset + 3])
      guard bytes.count - offset - 4 >= length else { throw CocoaError(.fileReadCorruptFile) }
      result.append(Array(bytes[offset..<offset + 4 + length]))
      offset += 4 + length
    }
    return result
  }
}

extension ReleaseFixtures {
  /// Separate the native header from the frames so iterator tests can verify both.
  public static func nativeParts(_ file: URL) throws -> (blocks: [[UInt8]], frames: Data) {
    let data = try Data(contentsOf: file)
    guard data.starts(with: "fLaC".utf8) else { throw CocoaError(.fileReadCorruptFile) }
    var offset = 4
    var blocks: [[UInt8]] = []
    while data.count - offset >= 4 {
      let end =
        offset + 4 + (Int(data[offset + 1]) << 16)
        + (Int(data[offset + 2]) << 8) + Int(data[offset + 3])
      guard end <= data.count else { throw CocoaError(.fileReadCorruptFile) }
      blocks.append(Array(data[offset..<end]))
      if data[offset] & 128 != 0 { return (blocks, Data(data[end...])) }
      offset = end
    }
    throw CocoaError(.fileReadCorruptFile)
  }
}
