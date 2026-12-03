// File comparisons from FLAC 1.5.0 test_flac.sh and test_streams.sh.
#if os(macOS) || os(Linux)
  import FLAC
  import FLACToolSupport
  import Foundation
  import XCTest

  final class ContainerCommandTests: XCTestCase {
    func testNonstandardSpeakerMaskSurvivesTranscoding() throws {
      let work = try CommandTestDirectory()
      defer { try? FileManager.default.removeItem(at: work.url) }
      let format = try PCMFormat(sampleRate: 48000, channels: 1, bitsPerSample: 16)
      let audio = PCMAudio(format: format, samples: [-10, 20, -30], channelMask: 8)
      let wave = Data(try writePCMFile(audio, kind: "wav"))
      try wave.write(to: work.file("speaker.wav"))
      try work.run("flac", ["-sf", "-o", "speaker.flac", "speaker.wav"])
      try work.run("flac", ["-sf", "-T", "TITLE=test", "-o", "retagged.flac", "speaker.flac"])
      XCTAssertEqual(
        try work.run("metaflac", ["--show-tag=WAVEFORMATEXTENSIBLE_CHANNEL_MASK", "retagged.flac"]),
        Data("WAVEFORMATEXTENSIBLE_CHANNEL_MASK=0x0008\n".utf8))
      XCTAssertEqual(try work.run("flac", ["-dcs", "retagged.flac"]), wave)
    }

    func testReleasePCMRoundTrips() throws {
      let work = try CommandTestDirectory()
      defer { try? FileManager.default.removeItem(at: work.url) }
      let tar = Process()
      tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
      tar.arguments = ["-xzf", work.fixtures.appendingPathComponent("pcm-roundtrips.tar.gz").path]
      tar.currentDirectoryURL = work.url
      try tar.run()
      tar.waitUntilExit()
      XCTAssertEqual(tar.terminationStatus, 0)
      let files = try FileManager.default.contentsOfDirectory(atPath: work.url.path).sorted()
      XCTAssertEqual(files.count, 432)
      let extended = ProcessInfo.processInfo.environment["FLAC_SWIFT_TEST_LEVEL"] != nil
      for name in files {
        let file = work.file(name)
        let ext = file.pathExtension
        let fields = file.deletingPathExtension().lastPathComponent.components(separatedBy: "-")
        if !extended && (fields[1] != "2" || fields[2] != "16" || !fields.contains("111")) {
          continue
        }
        let expected = try Data(contentsOf: file)
        var encode = ["-fsV", "--no-padding", "--lax"]
        var decode = ["-dfs"]
        if ext == "raw" {
          let spec = ["--force-raw-format", "--endian=little", "--sign=" + fields[3]]
          encode += spec + ["--channels=" + fields[1], "--bps=" + fields[2], "--sample-rate=44100"]
          decode += spec
        } else {
          encode.append("--channel-map=none")
          decode.append("--channel-map=none")
          if ext == "aifc" {
            decode.append(
              fields.last == "le" ? "--force-aiff-c-sowt-format" : "--force-aiff-c-none-format")
          }
        }
        func check(_ flac: String) throws {
          let output = "out." + ext
          try work.run("flac", decode + ["-o", output, flac])
          XCTAssertEqual(try Data(contentsOf: work.file(output)), expected, name)
        }
        try work.run("flac", encode + ["-o", "rt.flac", name])
        try check("rt.flac")
        if ext == "wav" {
          for ogg in [false, true] {
            let flags = ogg ? ["--ogg"] : []
            let first = ogg ? "rt.oga" : "rt.flac"
            let second = ogg ? "rt2.oga" : "rt2.flac"
            if ogg { try work.run("flac", encode + flags + ["-o", first, name]) }
            try work.run("flac", ["-fsV", "--lax"] + flags + ["-o", second, first])
            try check(second)
          }
        }
      }
    }

    func testReleaseNoiseOnStandardIO() throws {
      let work = try CommandTestDirectory()
      defer { try? FileManager.default.removeItem(at: work.url) }
      let extended = ProcessInfo.processInfo.environment["FLAC_SWIFT_TEST_LEVEL"] != nil
      var state: UInt64 = 4321
      let pcm = Data(
        (0..<(extended ? 65536 * 8 * 3 : 4096)).map { _ in
          state = state &* 6_364_136_223_846_793_005 &+ 1
          return UInt8(truncatingIfNeeded: state >> 32)
        })
      let raw = ["--force-raw-format", "--endian=little", "--sign=signed"]
      let encoded = try work.run(
        "flac",
        [
          "-0", "-fsVc", "--no-padding", "--channels=1",
          "--bps=8", "--sample-rate=44100",
        ] + raw + ["-"], input: pcm)
      XCTAssertEqual(try work.run("flac", ["-dfsc"] + raw + ["-"], input: encoded), pcm)
    }

    func testReleaseRangeFixtureConversions() throws {
      let work = try CommandTestDirectory()
      defer { try? FileManager.default.removeItem(at: work.url) }
      let master = Array("abcdefghijklmnopqrstuvwxyz1234567890ABCDEFGHIJKLMN".utf8)
      let slices = [
        0..<50, 10..<50, 11..<50, 20..<50, 30..<50, 40..<50, 0..<10, 0..<20, 0..<30,
        0..<39, 0..<40, 10..<30, 10..<39, 10..<40, 20..<30, 20..<40,
      ]
      let extended = ProcessInfo.processInfo.environment["FLAC_SWIFT_TEST_LEVEL"] != nil
      for slice in slices.prefix(extended ? slices.count : 2) {
        let bytes = Array(master[slice])
        try Data(bytes).write(to: work.file("slice.raw"))
        let encode = ["-fsV", "--no-padding", "--lax"]
        try work.run(
          "flac",
          encode + [
            "--force-raw-format", "--endian=big", "--sign=signed",
            "--sample-rate=10", "--bps=8", "--channels=1", "slice.raw",
          ])
        try work.run("flac", ["-dfs", "slice.flac"])
        try work.run("flac", ["-dfs", "slice.flac", "-o", "slice.aiff"])
        for ext in ["wav", "aiff"] {
          let pcm = try readPCMFile(Array(Data(contentsOf: work.file("slice." + ext))))
          XCTAssertEqual(pcm.samples, bytes.map(Int32.init))
        }
        try work.run("flac", encode + ["--ogg", "slice.wav"])
        XCTAssertEqual(
          try FLACDecoder.decode(Array(Data(contentsOf: work.file("slice.oga")))).flatMap(
            \.samples), bytes.map(Int32.init))
      }
    }
  }
#endif
