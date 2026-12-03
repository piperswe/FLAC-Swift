import Foundation
import XCTest

@testable import FLAC

final class CodecTests: XCTestCase {
  let pcm: [Int32] = (0..<9253).flatMap { i -> [Int32] in
    let sample = ((i * 73) % 431 - 215) * 83
    return [Int32(sample), Int32(sample + i % 13)]
  }

  func reference(_ level: Int) throws -> [UInt8] {
    Array(
      try Data(
        contentsOf: XCTUnwrap(
          Bundle.module.url(
            forResource: "level-\(level)", withExtension: "flac", subdirectory: "Fixtures"))))
  }

  func testReferenceDecodeAndSeek() throws {
    for level in 0...8 {
      let bytes = try reference(level)
      XCTAssertEqual(try FLACDecoder.decode(bytes).flatMap(\.samples), pcm)
      XCTAssertEqual(try FLACReader(bytes).read(from: 4033, count: 191), Array(pcm[8066..<8448]))
    }
  }

  func testWidePredictorsAgainstScalarLinux() throws {
    for (fixture, depth, preset) in [("stereo-24-5", 24, 5), ("steps-32-4", 32, 4)] {
      let file = try XCTUnwrap(
        Bundle.module.url(forResource: fixture, withExtension: "flac", subdirectory: "Fixtures"))
      let reference = try Array(Data(contentsOf: file))
      let decoded = try FLACDecoder.decode(reference).flatMap(\.samples)
      XCTAssertEqual(decoded.count, 12289 * 2)
      let format = try PCMFormat(sampleRate: 44100, channels: 2, bitsPerSample: depth)
      var options = try EncoderOptions(level: preset)
      options.verify = true
      for workers in [1, 4] {
        options.threads = workers
        let bytes = try FLACEncoder.encode(decoded, format: format, options: options)
        XCTAssertTrue(bytes == reference, "\(fixture) with \(workers) workers")
      }
    }
  }

  func testReferenceEncoding() throws {
    let format = try PCMFormat(sampleRate: 44100, channels: 2, bitsPerSample: 16)
    for level in 0...8 {
      let ref = try reference(level)
      var options = try EncoderOptions(level: level)
      options.verify = true
      let encoded = try FLACEncoder.encode(pcm, format: format, options: options)
      if let directory = ProcessInfo.processInfo.environment["FLAC_TEST_OUTPUT"] {
        try Data(encoded).write(
          to: URL(fileURLWithPath: directory).appendingPathComponent("swift-\(level).flac"))
      }
      let first = zip(ref, encoded).firstIndexOfDifference
      XCTAssertTrue(
        ref == encoded,
        "preset \(level) first differing byte \(first ?? -1), sizes \(ref.count) and \(encoded.count)"
      )
    }
  }
}
extension Sequence where Element == (UInt8, UInt8) {
  fileprivate var firstIndexOfDifference: Int? {
    enumerated().first { $0.element.0 != $0.element.1 }?.offset
  }
}
