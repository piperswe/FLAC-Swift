// generate_signed_raw, generate_unsigned_raw, generate_wav and generate_aiff
// from FLAC 1.5.0 src/test_streams/main.c. See COPYING.GPL.
import FLAC
import FLACToolSupport
import Foundation
import XCTest

final class PCMGeneratorTests: XCTestCase {
  func testReleasePCMFixtureGenerator() throws {
    let fixture = try XCTUnwrap(Bundle.module.resourceURL).appendingPathComponent(
      "Fixtures/pcm-generator.tsv")
    let reference = try String(contentsOf: fixture, encoding: .utf8)
    var hashes = Dictionary(
      uniqueKeysWithValues: try reference.split(separator: "\n").map { line in
        let fields = line.split(separator: "\t")
        return (String(fields[0]), try XCTUnwrap(UInt64(fields[1], radix: 16)))
      })
    var noise: UInt32 = 4321
    for channels in [1, 2, 4, 8] {
      for bits in stride(from: 8, through: 24, by: 4) {
        let format = try PCMFormat(sampleRate: 44100, channels: channels, bitsPerSample: bits)
        let scale = Double((1 << (bits - 1)) - 1)
        for count in [1, 111, 4777] {
          let kinds =
            ["aiff", "aifc", "sowt", "wav", "rf64", "w64"]
            + (bits % 8 == 0 ? ["signed", "unsigned"] : [])
          for kind in kinds {
            let raw = kind == "signed" || kind == "unsigned"
            var theta1 = 0.0
            var theta2 = 0.0
            var samples = [Int32]()
            samples.reserveCapacity(count * channels)
            for _ in 0..<count {
              let value = (0.61 * sin(theta1) + 0.37 * sin(theta2)) * scale
              let base = Int32((kind == "unsigned" ? scale * 0.5 : 0) + value + 0.5)
              for _ in 0..<channels {
                noise = noise &* 1_664_525 &+ 1_013_904_223
                var sample = base + Int32(noise >> 28) - 8
                // The release writes its generated low byte directly into 8-bit WAVE.
                if bits == 8 && ["wav", "rf64", "w64"].contains(kind) { sample ^= 128 }
                samples.append(sample)
              }
              theta1 += 2 * Double.pi / (44100.0 / 441.0)
              theta2 += 2 * Double.pi / (44100.0 / 661.5)
            }
            let pcm = PCMAudio(format: format, samples: samples)
            let bytes =
              try raw
              ? writeRaw(pcm, little: true, signed: true)
              : writePCMFile(pcm, kind: kind, channelMap: false)
            let prefix = "rt-\(channels)-\(bits)-"
            let name = raw ? prefix + "\(kind)-\(count).raw" : prefix + "\(count)." + kind
            let originalName = kind == "sowt" ? prefix + "\(count)-le.aifc" : name
            let hash = bytes.reduce(UInt64(0xcbf2_9ce4_8422_2325)) {
              ($0 ^ UInt64($1)) &* 0x100_0000_01b3
            }
            XCTAssertEqual(hash, hashes.removeValue(forKey: originalName), originalName)
          }
        }
      }
    }
    XCTAssertTrue(hashes.isEmpty)
  }
}
