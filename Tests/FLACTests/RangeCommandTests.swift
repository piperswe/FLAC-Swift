// Sample selections from FLAC 1.5.0 test_flac.sh. See COPYING.Xiph.
#if os(macOS) || os(Linux)
  import FLAC
  import FLACToolSupport
  import Foundation
  import XCTest

  final class RangeCommandTests: XCTestCase {
    func testSkipUntilAndCue() throws {
      let work = try CommandTestDirectory()
      defer { try? FileManager.default.removeItem(at: work.url) }
      let sampleBytes = Array("abcdefghijklmnopqrstuvwxyz1234567890ABCDEFGHIJKLMN".utf8)
      let format = try PCMFormat(sampleRate: 10, channels: 1, bitsPerSample: 8)
      let samples = sampleBytes.map(Int32.init)
      let pcm = PCMAudio(format: format, samples: samples)
      try Data(sampleBytes).write(to: work.file("master.raw"))
      let rawFormat = ["--force-raw-format", "--endian=big", "--sign=signed"]
      let rawInput = rawFormat + ["--channels=1", "--bps=8", "--sample-rate=10"]
      let extended = ProcessInfo.processInfo.environment["FLAC_SWIFT_TEST_LEVEL"] != nil
      let inputKinds = extended ? ["raw", "wav", "aiff", "flac"] : ["raw"]
      for kind in ["wav", "aiff"] {
        try Data(writePCMFile(pcm, kind: kind)).write(to: work.file("master." + kind))
      }
      try FLACEncoder.encode(samples, format: format, to: work.file("master.flac"))
      let cue = """
        CATALOG 1234567890123
        FILE "blah" WAVE
          TRACK 01 AUDIO
            INDEX 01 0
            INDEX 02 10
            INDEX 03 20
          TRACK 02 AUDIO
            INDEX 01 30
          TRACK 04 AUDIO
            INDEX 01 40
        """
      try Data(cue.utf8).write(to: work.file("cuetest.cue"))
      let ranges: [([String], Range<Int>)] = [
        (["--skip=10"], 10..<50),
        (["--skip=0:01"], 10..<50),
        (["--skip=0:01.1001"], 11..<50),
        (["--until=40"], 0..<40),
        (["--until=0:04"], 0..<40),
        (["--until=0:03.9001"], 0..<39),
        (["--until=-10"], 0..<40),
        (["--until=-0:01"], 0..<40),
        (["--until=-0:01.1001"], 0..<39),
        (["--skip=10", "--until=40"], 10..<40),
        (["--skip=10", "--until=0:04"], 10..<40),
        (["--skip=10", "--until=0:03.9001"], 10..<39),
        (["--skip=10", "--until=+30"], 10..<40),
        (["--skip=10", "--until=+0:03"], 10..<40),
        (["--skip=10", "--until=+0:02.9001"], 10..<39),
        (["--skip=10", "--until=-10"], 10..<40),
        (["--skip=10", "--until=-0:01"], 10..<40),
        (["--skip=10", "--until=-0:01.1001"], 10..<39),
      ]
      let cues: [([String], Range<Int>)] = [
        (["--cue=-"], 0..<50),
        (["--cue=1.0"], 0..<50),
        (["--cue=1.0-"], 0..<50),
        (["--cue=1.1"], 0..<50),
        (["--cue=1.1-"], 0..<50),
        (["--cue=1.2"], 10..<50),
        (["--cue=1.2-"], 10..<50),
        (["--cue=1.4"], 20..<50),
        (["--cue=1.4-"], 20..<50),
        (["--cue=-5.0"], 0..<50),
        (["--cue=-4.1"], 0..<40),
        (["--cue=-3.1"], 0..<40),
        (["--cue=-1.4"], 0..<30),
        (["--cue=1.0-5.0"], 0..<50),
        (["--cue=1.1-5.0"], 0..<50),
        (["--cue=1.2-4.1"], 10..<40),
        (["--cue=1.4-2.0"], 20..<30),
      ]
      for kind in inputKinds {
        let source = "master." + kind
        let inputFlags = kind == "raw" ? rawInput : []
        for ogg in (extended && kind != "flac" ? [false, true] : [false]) {
          let flags =
            ["-fsV", "--no-padding", "--lax"] + inputFlags
            + (ogg ? ["--ogg", "--serial-number=42"] : [])
          let chopped = ogg ? "slice.oga" : "slice.flac"
          let master = ogg ? "cued.oga" : "cued.flac"
          try work.run("flac", flags + ["--cuesheet=cuetest.cue", "-o", master, source])
          for (selection, range) in ranges {
            try work.run("flac", flags + selection + ["-o", chopped, source])
            let encoded = Array(try Data(contentsOf: work.file(chopped)))
            XCTAssertEqual(
              try FLACDecoder.decode(encoded).flatMap(\.samples), Array(samples[range]),
              selection.joined(separator: " "))
          }
          for (selection, range) in ranges + cues {
            let result = "decoded." + kind
            // The reference uses a FLAC-to-FLAC transcode for FLAC output.
            let outputFlags = kind == "flac" ? ["-fs"] : ["-dfs"] + (kind == "raw" ? rawFormat : [])
            try work.run("flac", outputFlags + selection + ["-o", result, master])
            let data = Array(try Data(contentsOf: work.file(result)))
            let decoded: [Int32]
            switch kind {
            case "raw": decoded = data.map { Int32(Int8(bitPattern: $0)) }
            case "flac": decoded = try FLACDecoder.decode(data).flatMap(\.samples)
            default: decoded = try readPCMFile(data).samples
            }
            XCTAssertEqual(decoded, Array(samples[range]), selection.joined(separator: " "))
          }
        }
      }
    }
  }
#endif
