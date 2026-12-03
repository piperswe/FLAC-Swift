import FLAC
import FLACToolSupport
// Test signals and parameter sets from FLAC 1.5.0 test_streams. See COPYING.GPL.
import Foundation
import XCTest

final class GeneratedStreamTests: XCTestCase {
  private var level: Int? {
    ProcessInfo.processInfo.environment["FLAC_SWIFT_TEST_LEVEL"].flatMap(Int.init)
  }

  private func options(_ preset: Int = 0) throws -> EncoderOptions {
    var config = try EncoderOptions(level: preset)
    config.maximumLPCOrder = (level ?? 0) > 1 ? 32 : 16
    config.exhaustiveModelSearch = true
    config.searchCoefficientPrecision = true
    config.midSide = true
    config.verify = true
    config.threads = 2
    return config
  }

  private func check(
    _ name: String, _ samples: [Int32], channels: Int, depth: Int, rate: Int = 44100,
    config: EncoderOptions
  ) throws {
    let f = try PCMFormat(sampleRate: rate, channels: channels, bitsPerSample: depth)
    let bytes = try FLACEncoder.encode(samples, format: f, options: config)
    let decoded = try FLACDecoder.decode(bytes).flatMap(\.samples)
    XCTAssertTrue(decoded == samples, name)
  }

  func testShortAndFullScaleStreams() throws {
    let config = try options()
    let short: [[Int32]] = [
      [-32768], [-32768, 32767], [-25, 0, 25, 50, 100],
      [-25, 500, 0, 400, 25, 300, 50, 200, 100, 100],
    ]
    for (i, pcm) in short.enumerated() {
      try check("test0\(i+1)", pcm, channels: i % 2 + 1, depth: 16, config: config)
    }
    let patterns = [
      [1, -1], [1, 1, -1], [1, -1, -1], [1, -1, 1, -1], [1, -1, -1, 1], [1, -1, 1, 1, -1],
      [1, -1, -1, 1, -1],
    ]
    for depth in [8, 16, 24, 32] {
      let minimum = -(Int64(1) << (depth - 1))
      for (i, pattern) in patterns.enumerated() {
        let pcm = (0..<(100 * pattern.count)).map {
          Int32(pattern[$0 % pattern.count] > 0 ? -minimum - 1 : minimum)
        }
        try check("fsd\(depth)-0\(i+1)", pcm, channels: 1, depth: depth, config: config)
      }
    }
    let wasted = (0..<1000).flatMap { [Int32(($0 % 2000) << 2), Int32(($0 % 1000) << 3)] }
    try check("wbps16-01", wasted, channels: 1, depth: 16, config: config)
  }

  private struct Tone {
    let id: Int
    var channels: Int { id < 10 ? 1 : 2 }
    var rate: Int {
      switch id {
      case 0, 10, 11: return 48000
      case 1, 12: return 96000
      default: return 44100
      }
    }
    func samples(depth: Int, count: Int) -> [Int32] {
      let index = id % 5
      let frequencies = [(441.0, 441.0), (441, 661.5), (441, 882), (441, 4410), (8820, 4410)]
      let amplitudes = [(0.50, 0.49), (0.61, 0.37), (0.50, 0.49), (0.50, 0.49), (0.70, 0.29)]
      let (f1, f2) = frequencies[index]
      let (a1, a2) = amplitudes[index]
      let multiplier = id >= 15 ? [0.5, 2, 0.7, 1.3, 0.1][index] : 1.0
      let scale = Double((Int64(1) << (depth - 1)) - 1)
      let d1 = 2 * Double.pi / (Double(rate) / f1)
      let d2 = 2 * Double.pi / (Double(rate) / f2)
      var t1 = 0.0
      var t2 = 0.0
      var result = [Int32]()
      result.reserveCapacity(count * channels)
      for _ in 0..<count {
        result.append(Int32((a1 * sin(t1) + a2 * sin(t2)) * scale + 0.5))
        if channels == 2 {
          result.append(
            Int32(-(a1 * sin(t1 * multiplier) + a2 * sin(t2 * multiplier)) * scale + 0.5))
        }
        t1 += d1
        t2 += d2
      }
      return result
    }
  }

  func testSineStreams() throws {
    var config = try options()
    config.searchCoefficientPrecision = false
    for depth in [8, 16, 24, 32] {
      for id in Array(0...4) + Array(10...19) {
        let tone = Tone(id: id)
        let samples = tone.samples(depth: depth, count: level == nil ? 577 : 200000)
        try check(
          "sine\(depth)-\(id)", samples, channels: tone.channels, depth: depth, rate: tone.rate,
          config: config)
      }
    }
  }

  func testSmallBlockAndLPCOrders() throws {
    let noise = (0..<32).map { Int32(($0 * 109 + 51) % 256 - 128) }
    for size in 16...33 {
      for order in [0, 1, 2, 3, 4, 5, 7, 8, 9, 15, 16, 17, 31, 32] where order <= size {
        for mode in 0...3 {
          var config = try options(8)
          config.blockSize = size
          config.maximumLPCOrder = order
          config.allowVerbatim = mode == 0 || mode == 3
          config.allowConstant = config.allowVerbatim
          config.allowFixed = mode != 2
          if mode == 3 { config.setApodization("subdivide_tukey(32)") }
          try check(
            "noise8m32 block=\(size) order=\(order) mode=\(mode)", noise, channels: 1, depth: 8,
            config: config)
        }
      }
    }
  }

  func testFrameHeaderVariations() throws {
    let pcm = Tone(id: 1).samples(depth: 16, count: level == nil ? 1025 : 200000)
    var config = try options()
    for size in [config.maximumLPCOrder, 65535] {
      config.blockSize = size
      try check("sine16-01 block=\(size)", pcm, channels: 1, depth: 16, config: config)
    }
    config = try options()
    for rate in [9, 90, 90000] {
      try check("sine16-01 rate=\(rate)", pcm, channels: 1, depth: 16, rate: rate, config: config)
    }
  }

  private func variant(preset: Int, disable: Int, extra: Int) throws -> EncoderOptions {
    var config = try EncoderOptions(level: preset)
    config.allowConstant = disable == 0
    config.allowVerbatim = disable == 0
    config.allowFixed = disable != 2
    config.exhaustiveModelSearch = extra == 2
    config.searchCoefficientPrecision = extra == 1
    config.verify = true
    config.threads = 2
    return config
  }

  func testSineOptionsAndCorruption() throws {
    let ids = Array(0...4) + Array(10...19)
    let full = level != nil
    for depth in (full ? [8, 16, 24] : [16]) {
      for id in (full ? ids : [2, 11]) {
        let tone = Tone(id: id)
        let pcm = tone.samples(depth: depth, count: full ? 200000 : 16384)
        let format = try PCMFormat(sampleRate: 44100, channels: tone.channels, bitsPerSample: depth)
        let corrupt = depth == 16 && id < 15 || (level ?? 0) > 1
        guard depth == 16 || corrupt else { continue }
        for disable in 0...((level ?? 0) > 0 ? 2 : 0) {
          for preset in (full ? [0, 1, 2, 4, 5, 6, 8] : [5]) {
            for extra in 0...((level ?? 0) > 0 ? 2 : 0) {
              var config = try variant(preset: preset, disable: disable, extra: extra)
              if !full { config.blockSize = 576 }
              var bytes = try FLACEncoder.encode(pcm, format: format, options: config)
              let name = "sine\(depth)-\(id) level=\(preset) disable=\(disable) extra=\(extra)"
              XCTAssertTrue(try FLACDecoder.decode(bytes).flatMap(\.samples) == pcm, name)
              if corrupt {
                let size = bytes.count / 13
                let garbage = Array("garbage\n".utf8)
                for i in 0..<2 * size {
                  bytes[size + i] = garbage[i % garbage.count]
                  bytes[4 * size + i] = 0
                  bytes[7 * size + i] = 255
                }
                bytes.removeSubrange(10 * size..<12 * size)
                var recovered = 0
                let decoder = FLACDecoder(recoverErrors: true) { recovered += $0.samples.count }
                try decoder.feed(bytes)
                try decoder.finish()
                XCTAssertEqual(recovered, pcm.count, name)
              }
            }
          }
          if (level ?? 0) > 1 && depth == 16 {
            var config = try options()
            config.blockSize = 16384
            config.maximumPartitionOrder = 8
            config.allowConstant = disable == 0
            config.allowVerbatim = disable == 0
            config.allowFixed = disable != 2
            try check(
              "sine16-\(id) extended", pcm, channels: tone.channels, depth: 16, config: config)
          }
        }
      }
    }
  }

  func testNoiseOptions() throws {
    let full = level != nil
    var state: UInt64 = 4321
    let bytes: [UInt8] = (0..<(full ? 65536 * 8 * 3 : 4096)).map { _ in
      state = state &* 6_364_136_223_846_793_005 &+ 1
      return UInt8(truncatingIfNeeded: state >> 32)
    }
    for disable in 0...((level ?? 0) > 0 ? 2 : 0) {
      for channels in ((level ?? 0) > 1 ? [1, 2, 4, 8] : [1, 2]) {
        for depth in [8, 16, 24, 32] {
          let format = try PCMFormat(sampleRate: 44100, channels: channels, bitsPerSample: depth)
          let unit = channels * depth / 8
          let pcm = try readRaw(
            Array(bytes.prefix(bytes.count / unit * unit)), format: format, little: true,
            signed: true
          ).samples
          for preset in (full ? Array(0...8) : [0, 8]) {
            for extra in 0...((level ?? 0) > 0 ? 2 : 0) where extra != 1 || preset > 2 {
              for size in ((level ?? 0) > 0 ? [0, 32, 32768, 65535] : [0]) {
                var config = try variant(preset: preset, disable: disable, extra: extra)
                if size != 0 { config.blockSize = size }
                try check(
                  "noise level=\(preset) size=\(size) disable=\(disable) extra=\(extra)",
                  pcm, channels: channels, depth: depth, config: config)
              }
            }
          }
          if (level ?? 0) > 1 {
            var config = try options()
            config.blockSize = 16384
            config.maximumPartitionOrder = 8
            config.allowConstant = disable == 0
            config.allowVerbatim = disable == 0
            config.allowFixed = disable != 2
            try check("noise extended", pcm, channels: channels, depth: depth, config: config)
          }
        }
      }
    }
  }

  func testNoisySineCompression() throws {
    let count = 44100 * (level == nil ? 1 : 300)
    var state: UInt64 = 0x1243456
    var previous = 0.0
    let pcm: [Int32] = (0..<count).map { i in
      for _ in 0..<3 { state = state &* 11117 &+ 211231 }
      let noise = Double(Int32(truncatingIfNeeded: state)) / (Double(Int32.max) * 1.000001)
      previous = 0.2 * noise - 0.9 * previous
      let sample = (previous + sin(2 * Double(i) * Double.pi / 32)) * 0.4
      return Int32(Float(sample * 32700).rounded(.toNearestOrEven))
    }
    let f = try PCMFormat(sampleRate: 44100, channels: 1, bitsPerSample: 16)
    var previousSize = count * 2
    for preset in 0...8 {
      let bytes = try FLACEncoder.encode(pcm, format: f, options: EncoderOptions(level: preset))
      XCTAssertLessThanOrEqual(bytes.count, previousSize, "test_compression level \(preset)")
      previousSize = bytes.count + 10
    }
  }
}
