// FLAC 1.5.0 test_flac.sh command-line cases. See COPYING.Xiph.
#if os(macOS) || os(Linux)
  import Foundation
  import XCTest
  import FLAC
  import FLACToolSupport

  final class FlacCommandTests: XCTestCase {
    func testClusteredOptionsAndLiteralFilenames() throws {
      let work = try CommandTestDirectory()
      defer { try? FileManager.default.removeItem(at: work.url) }
      let source = work.fixtures.appendingPathComponent("level-5.flac")
      try FileManager.default.copyItem(at: source, to: work.file("-bsource.flac"))
      try work.run("flac", ["-dfo-linput.wav", "--", "-bsource.flac"])
      try work.run("flac", ["-8sfVb576", "--no-seekt", "-o", "-boutput.flac", "--", "-linput.wav"])
      try work.run(
        "flac",
        [
          "--best", "-s", "--force", "--verify", "--blocksize=576",
          "--no-seektable", "--output-name=other.flac", "--", "-linput.wav",
        ])
      XCTAssertEqual(
        try Data(contentsOf: work.file("-boutput.flac")),
        try Data(contentsOf: work.file("other.flac")))
      try work.run("metaflac", ["-oedited.flac", "--set-tag=TITLE=literal", "--", "-boutput.flac"])
      XCTAssertEqual(
        try work.run("metaflac", ["--show-t", "TITLE", "edited.flac"], success: false), Data())
      XCTAssertEqual(
        try work.run("metaflac", ["--show-ta", "TITLE", "edited.flac"]),
        Data("TITLE=literal\n".utf8))
      XCTAssertEqual(try work.run("flac", ["--vers"]), Data("flac 1.5.0\n".utf8))
      for flags in [
        ["--hel=x"], ["--help", "--ver"], ["-9"], ["-dta"], ["--test", "--skip=1"],
        ["-d", "--sign=signed"], ["-d", "--force-aiff-format", "--force-rf64-format"],
      ] {
        try work.run("flac", flags + [source.path], success: false)
      }
      try work.run("metaflac", ["--version", "--show-m"], success: false)
    }

    func testFlacToFlacMetadata() throws {
      let work = try CommandTestDirectory()
      defer { try? FileManager.default.removeItem(at: work.url) }
      let inputs = work.fixtures.appendingPathComponent("transcode")
      let cases: [(String, String, [String])] = [
        ("case00a", "input-SCVAUP.flac", []),
        ("case01a", "input-SCVPAP.flac", []),
        ("case01b", "input-SCVPAP.flac", ["--no-padding"]),
        ("case01c", "input-SCVPAP.flac", ["-P", "1234"]),
        ("case01d", "input-SCVA.flac", ["-P", "1234"]),
        ("case01e", "input-SCVA.flac", []),
        ("case02a", "input-SCPAP.flac", []),
        ("case02b", "input-SCPAP.flac", ["--tag=artist=0"]),
        ("case02c", "input-SCVAUP.flac", ["--tag=artist=0"]),
        ("case03a", "input-SVAUP.flac", ["--cuesheet=\(inputs.path)/input0.cue"]),
        ("case03b", "input-SCVAUP.flac", ["--cuesheet=\(inputs.path)/input0.cue"]),
        ("case03c", "input-SCVAUP.flac", ["--skip=1"]),
        ("case04a", "input-VA.flac", ["--no-padding", "--no-seektable"]),
        ("case04b", "input-VA.flac", ["--no-padding", "-S", "5x"]),
        ("case04c", "input-VA.flac", ["--no-padding"]),
        ("case04d", "input-SCVA.flac", ["--no-padding", "--no-seektable"]),
        ("case04e", "input-SCVA.flac", ["--no-padding", "-S", "5x"]),
      ]
      for (id, input, flags) in cases {
        try work.run(
          "flac", ["-f", "-o", "out.flac"] + flags + [inputs.appendingPathComponent(input).path])
        let actual = String(
          decoding: try work.run("metaflac", ["--list", "out.flac"]), as: UTF8.self)
        let filtered = actual.components(separatedBy: "\n").filter {
          !$0.hasPrefix("  vendor string: ") && !$0.hasPrefix("  minimum blocksize: ")
            && !$0.hasPrefix("  maximum blocksize: ") && !$0.hasPrefix("  minimum framesize: ")
            && !$0.hasPrefix("  maximum framesize: ")
        }.map { line in
          line.components(separatedBy: ", stream_offset").first!.replacingOccurrences(
            of: "length:.*", with: "length: XXX", options: .regularExpression)
        }.joined(separator: "\n")
        let expected = try String(
          contentsOf: inputs.appendingPathComponent(id + "-expect.meta"), encoding: .utf8)
        XCTAssertEqual(
          filtered.filter { !$0.isWhitespace }, expected.filter { !$0.isWhitespace }, id)
      }
      for name in ["שלום.flac", "🤔.flac"] {
        try work.run("flac", ["-df", "-o", "out.wav", inputs.appendingPathComponent(name).path])
        XCTAssertFalse(try Data(contentsOf: work.file("out.wav")).isEmpty)
        try work.run("flac", ["out.wav", "-o", name])
        let decoded = try FLACDecoder.decode(Array(Data(contentsOf: work.file(name))))
        XCTAssertEqual(
          decoded.flatMap(\.samples),
          try readPCMFile(Array(Data(contentsOf: work.file("out.wav")))).samples)
      }
    }

    func testForeignMetadataRoundTrips() throws {
      let work = try CommandTestDirectory()
      defer { try? FileManager.default.removeItem(at: work.url) }
      let files = try FileManager.default.contentsOfDirectory(
        at: work.fixtures.appendingPathComponent("foreign"), includingPropertiesForKeys: nil)
      for file in files {
        let source = try Data(contentsOf: file)
        try work.run("flac", ["-f", "--keep-foreign-metadata", "-o", "encoded.flac", file.path])
        for output in ["decoded." + file.pathExtension, "decoded"] {
          try work.run("flac", ["-df", "--keep-foreign-metadata", "-o", output, "encoded.flac"])
          XCTAssertEqual(try Data(contentsOf: work.file(output)), source, file.lastPathComponent)
        }
      }
    }

    func testOptionalForeignMetadataAndForcedRawInput() throws {
      let work = try CommandTestDirectory()
      defer { try? FileManager.default.removeItem(at: work.url) }
      let source = work.fixtures.appendingPathComponent("level-5.flac")
      let plain = try work.run("flac", ["-dcs", source.path])
      try work.run(
        "flac", ["-ds", "--keep-foreign-metadata-if-present", "-o", "out.wav", source.path])
      let expected = try readPCMFile(Array(plain)).samples
      XCTAssertEqual(
        try readPCMFile(Array(Data(contentsOf: work.file("out.wav")))).samples, expected)
      for flags in [["--keep-foreign-metadata"], ["-w", "--keep-foreign-metadata-if-present"]] {
        try work.run("flac", ["-dfs", "-o", "out.wav"] + flags + [source.path], success: false)
      }
      let pcm = Data("fLaC12345678raw bytes".utf8)
      try pcm.write(to: work.file("in.raw"))
      let args = [
        "--force-raw-format", "--endian=little", "--sign=signed", "--bps=8", "--channels=1",
        "--sample-rate=8000",
      ]
      try work.run("flac", args + ["--input-size=4", "in.raw"], success: false)
      try work.run("flac", args + ["in.raw"])
      XCTAssertEqual(
        try work.run(
          "flac", ["-dcs", "--force-raw-format", "--sign=signed", "--endian=little", "in.flac"]),
        pcm)
    }

    func testStreamableSubsetAndLax() throws {
      let work = try CommandTestDirectory()
      defer { try? FileManager.default.removeItem(at: work.url) }
      try Data(repeating: 7, count: 4096).write(to: work.file("in.raw"))
      let raw = [
        "-f", "--force-raw-format", "--endian=little", "--sign=signed", "--channels=1",
        "--bps=16", "--sample-rate=44100", "-o", "out.flac",
      ]
      for flags in [
        ["-b4609"], ["-r9"], ["-l13"], ["--sample-rate=65537"], ["--sample-rate=655360"],
      ] {
        try work.run("flac", raw + flags + ["in.raw"], success: false)
        try work.run("flac", raw + ["--lax"] + flags + ["in.raw"])
        try work.run("flac", raw + ["--lax", "--no-lax"] + flags + ["in.raw"], success: false)
      }
      try work.run("flac", raw + ["-b4608", "-r8", "-l12", "in.raw"])
      try work.run("flac", raw + ["--sample-rate=96000", "-b16384", "-l32", "in.raw"])
    }

    func testFractionalBlocks() throws {
      let format = try PCMFormat(sampleRate: 44100, channels: 2, bitsPerSample: 16)
      for (size, centers) in [
        (33, [33, 2048]), (256, [256, 512, 1024, 2048, 4096]), (2048, [1024, 2048, 4096]),
        (4608, [1024, 2048, 4096, 4608, 8192, 16384]),
      ] {
        var options = try EncoderOptions()
        options.blockSize = size
        options.verify = true
        for center in centers {
          for n in center - 2...center + 2 {
            let pcm = (0..<(n * 2)).map { Int32(($0 * 12345) % 65536 - 32768) }
            var data: [UInt8] = []
            let encoder = try FLACEncoder(format: format, options: options, write: { data += $0 })
            for start in stride(from: 0, to: pcm.count, by: 4096) {
              try encoder.feed(interleaved: Array(pcm[start..<min(pcm.count, start + 4096)]))
            }
            try encoder.finish()
            XCTAssertTrue(
              try FLACDecoder.decode(data).flatMap(\.samples) == pcm, "block \(size), samples \(n)")
          }
        }
      }
    }
  }
#endif
