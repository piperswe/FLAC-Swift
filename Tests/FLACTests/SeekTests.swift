import FLAC
import FLACToolSupport
// Port of the tiny, small, seek-table, unknown-length and chained seeking cases.
import Foundation
import XCTest

final class SeekTests: XCTestCase {
  func testReleaseSeekMatrix() throws {
    let extended = Int(ProcessInfo.processInfo.environment["FLAC_SWIFT_TEST_LEVEL"] ?? "") ?? -1
    var state: UInt64 = 4321
    func random() -> UInt64 {
      state = state &* 6_364_136_223_846_793_005 &+ 1
      return state >> 16
    }
    for channels in [1, 2] {
      let depth = channels == 1 ? 8 : 16
      let format = try PCMFormat(sampleRate: 44100, channels: channels, bitsPerSample: depth)
      let count = channels == 1 ? 32 : extended >= 0 ? 393216 : 4359
      let pcm = (0..<count * channels).map { _ in
        Int32(truncatingIfNeeded: random()) >> (32 - depth)
      }
      var options = try EncoderOptions()
      options.blockSize = 576
      let iterations = channels == 2 && extended > 1 ? 10000 : 100
      func check(_ reader: FLACReader, samples: [Int32]) throws {
        let length = samples.count / channels
        for i in 0..<iterations {
          let start = i < 10 ? i : i < 20 ? length - (i - 10) : Int(random() % UInt64(length))
          let n = min(73, length - start)
          XCTAssertEqual(
            try reader.read(from: UInt64(start), count: 73),
            Array(samples[start * channels..<(start + n) * channels]))
        }
      }
      for withTable in [false, true] {
        let blocks: [MetadataBlock] =
          withTable
          ? [try .seekTable(seekTemplate(["10x"], samples: count, sampleRate: 44100))] : []
        let native = try FLACEncoder.encode(pcm, format: format, options: options, metadata: blocks)
        try check(FLACReader(native), samples: pcm)
        var header = try FLACMetadata(native)
        header.streamInfo.totalSamples = 0
        try check(FLACReader(header.encoded() + native.dropFirst(header.audioOffset)), samples: pcm)
      }
      let first = try FLACEncoder.encode(
        pcm, format: format, options: options, container: .ogg(serialNumber: 11))
      try check(FLACReader(first), samples: pcm)
      let tail = Array(pcm.suffix(min(187500, count / 2) * channels))
      let second = try FLACEncoder.encode(
        tail, format: format, options: options, container: .ogg(serialNumber: 12))
      let chained = try FLACReader(first + second)
      XCTAssertEqual(chained.linkMetadata.count, 2)
      try check(chained, samples: pcm + tail)
      XCTAssertEqual(
        try chained.read(from: UInt64(count - 2), count: 5),
        Array(pcm.suffix(2 * channels) + tail.prefix(3 * channels)))
    }
  }
}
