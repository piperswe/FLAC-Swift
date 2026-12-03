import FLAC
import FLACToolSupport
import Foundation
import XCTest

final class UpstreamTests: XCTestCase {
  // test_replaygain.sh and test_streams/generate_replaygain_tone.
  func testReplayGainFrequenciesAndHarmonics() throws {
    let cases = [
      (8000, -12.73), (11025, -12.91), (12000, -12.98), (16000, -13.27), (18900, -13.41),
      (22050, -13.77), (24000, -13.82), (28000, -14.06), (32000, -14.08), (36000, -14.12),
      (37800, -14.18), (44100, -14.17), (48000, -14.16), (96000, -14.16), (192000, -14.16),
    ]
    for (rate, expected) in cases {
      let format = try PCMFormat(sampleRate: rate, channels: 1, bitsPerSample: 24)
      let samples = (0..<220500).map {
        Int32(sin(2 * Double.pi * 1000 * Double($0) / Double(rate)) * 8_388_607)
      }
      let analysis = try ReplayGain(audio: PCMAudio(format: format, samples: samples))
      XCTAssertEqual(Double(analysis.gain), expected, accuracy: 0.001, "sample rate \(rate)")
    }
  }
  // test_flac.sh PCM round trips across channel counts, storage widths and short final blocks.
  func testPCMContainerMatrix() throws {
    for channels in [1, 2, 4, 8] {
      for depth in [8, 12, 16, 20, 24, 32] {
        let format = try PCMFormat(sampleRate: 44100, channels: channels, bitsPerSample: depth)
        for n in [1, 111, 4777] {
          let samples = (0..<n * channels).map {
            Int32(truncatingIfNeeded: $0 &* 0x56a4_df1d) >> (32 - depth)
          }
          let pcm = PCMAudio(format: format, samples: samples)
          for kind in ["wav", "rf64", "w64", "aiff", "aifc"] {
            let decoded = try readPCMFile(writePCMFile(pcm, kind: kind))
            XCTAssertEqual(decoded.format, format)
            XCTAssertEqual(decoded.samples, samples)
          }
          for little in [false, true] {
            for signed in [false, true] {
              XCTAssertEqual(
                try readRaw(
                  writeRaw(pcm, little: little, signed: signed), format: format, little: little,
                  signed: signed
                ).samples, samples)
            }
          }
        }
      }
    }
  }
}
