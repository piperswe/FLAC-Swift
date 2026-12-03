// File, pipe and multi-input cases from FLAC 1.5.0 test_flac.sh. See COPYING.Xiph.
#if os(macOS) || os(Linux)
  import FLAC
  import FLACToolSupport
  import Foundation
  import XCTest

  final class FileCommandTests: XCTestCase {
    private let raw = ["--force-raw-format", "--endian=big", "--sign=signed"]
    private let mono = ["--sample-rate=44100", "--bps=8", "--channels=1"]

    func testSequentialHeadersAndCompressionFailures() throws {
      let work = try CommandTestDirectory()
      defer { try? FileManager.default.removeItem(at: work.url) }
      let pcm = Data(repeating: 0, count: 250)
      try pcm.write(to: work.file("short.raw"))
      let flags = raw + mono + ["-s", "--error-on-compression-fail"]
      let streamed = try work.run(
        "flac", flags + ["--input-size=250", "-S", "X", "-c", "-"], input: pcm, success: false)
      let header = try FLACMetadata(Array(streamed))
      XCTAssertEqual(header.streamInfo.totalSamples, 250)
      XCTAssertEqual(header.streamInfo.md5, Array(repeating: 0, count: 16))
      XCTAssertEqual(
        header.blocks.first, .seekTable([SeekPoint(sample: .max, offset: 0, samples: 0)]))
      XCTAssertTrue(
        try String(contentsOf: work.file("stderr"), encoding: .utf8).contains("Compression failed"))
      let unknown = try work.run("flac", flags + ["-c", "-"], input: pcm)
      XCTAssertEqual(try FLACMetadata(Array(unknown)).streamInfo.totalSamples, 0)
      XCTAssertFalse(try FLACMetadata(Array(unknown)).blocks.contains { $0.type == 3 })

      try work.run("flac", flags + ["--totally-silent", "short.raw"], success: false)
      XCTAssertTrue(try Data(contentsOf: work.file("stderr")).isEmpty)
      XCTAssertEqual(try work.run("flac", raw + ["-dc", "short.flac"]), pcm)
      try work.run("flac", flags + ["-f", "--no-error-on-compression-fail", "short.raw"])
      XCTAssertNotEqual(
        try FLACMetadata(file: work.file("short.flac")).streamInfo.md5, header.streamInfo.md5)
      try Data(repeating: 0, count: 16384).write(to: work.file("long.raw"))
      try work.run("flac", flags + ["-f", "short.raw", "long.raw"], success: false)
      XCTAssertEqual(try FLACMetadata(file: work.file("long.flac")).streamInfo.totalSamples, 16384)
    }

    func testInPlaceTranscodeKeepsInputAliasAndAttributes() throws {
      let work = try CommandTestDirectory()
      defer { try? FileManager.default.removeItem(at: work.url) }
      let fm = FileManager.default
      let original = work.fixtures.appendingPathComponent("level-5.flac")
      let src = work.file("source.flac")
      let date = Date(timeIntervalSince1970: 1_000_002)
      for name in ["source.flac", "alias.flac", "separate.flac"] {
        if fm.fileExists(atPath: src.path) { try fm.removeItem(at: src) }
        try fm.copyItem(at: original, to: src)
        try fm.setAttributes([.posixPermissions: 0o640, .modificationDate: date], ofItemAtPath: src.path)
        if name == "alias.flac" { try fm.linkItem(at: src, to: work.file(name)) }
        try work.run("flac", ["-sf", "--delete-input-file", "-o", name, src.path])
        let attributes = try fm.attributesOfItem(atPath: work.file(name).path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o640)
        XCTAssertEqual(attributes[.modificationDate] as? Date, date)
        XCTAssertEqual(fm.fileExists(atPath: src.path), name != "separate.flac")
      }
    }

    func testMultiFileOggSerialNumbersWrapAndChain() throws {
      let work = try CommandTestDirectory()
      defer { try? FileManager.default.removeItem(at: work.url) }
      let inputs = ["a", "b", "c"]
      for (index, name) in inputs.enumerated() {
        try Data(repeating: UInt8(index), count: 64).write(to: work.file(name + ".raw"))
      }
      for first in ["4294967295", "-1"] {
        try work.run("flac", raw + mono + ["-fs", "--ogg", "--serial-number=" + first] + inputs.map { $0 + ".raw" })
        var chain = Data()
        for (index, name) in inputs.enumerated() {
          let stream = try Data(contentsOf: work.file(name + ".oga"))
          let serial = stream[14..<18].enumerated().reduce(UInt32(0)) {
            $0 | (UInt32($1.element) << (8 * $1.offset))
          }
          XCTAssertEqual(serial, UInt32.max &+ UInt32(index))
          chain.append(stream)
        }
        try chain.write(to: work.file("chain.oga"))
        let pcm = try work.run("flac", raw + ["-cds", "--decode-chained-stream", "chain.oga"])
        XCTAssertEqual(pcm, Data(inputs.indices.flatMap { Array(repeating: UInt8($0), count: 64) }))
      }
    }

    func testOverwriteAndOutputPrefix() throws {
      let work = try CommandTestDirectory()
      defer { try? FileManager.default.removeItem(at: work.url) }
      let pcm = Data(0..<50)
      for dir in ["in", "out"] {
        try FileManager.default.createDirectory(
          at: work.file(dir), withIntermediateDirectories: false)
      }
      try pcm.write(to: work.file("in/50c.raw"))
      try Data([42]).write(to: work.file("in/50c.flac"))
      try work.run("flac", raw + mono + ["in/50c.raw"], success: false)
      XCTAssertEqual(try Data(contentsOf: work.file("in/50c.flac")), Data([42]))
      try work.run("flac", raw + mono + ["--force", "in/50c.raw"])
      let expected = try Data(contentsOf: work.file("in/50c.flac"))
      try work.run("flac", ["-d"] + raw + ["in/50c.flac"], success: false)
      try work.run("flac", ["-df"] + raw + ["in/50c.flac"])
      XCTAssertEqual(try Data(contentsOf: work.file("in/50c.raw")), pcm)
      try work.run("flac", raw + mono + ["--output-prefix=out/", "in/50c.raw"])
      XCTAssertEqual(try Data(contentsOf: work.file("out/50c.flac")), expected)
      try work.run("flac", ["-d"] + raw + ["--output-prefix=out/", "in/50c.flac"])
      XCTAssertEqual(try Data(contentsOf: work.file("out/50c.raw")), pcm)
    }

    func testInputSizeAndUnknownLengthContainerHeaders() throws {
      let work = try CommandTestDirectory()
      defer { try? FileManager.default.removeItem(at: work.url) }
      let pcm = Data(0..<50)
      try work.run(
        "flac", raw + mono + ["--input-size=50", "--skip=10", "-o", "skip.flac", "-"],
        input: pcm + Data([99]))
      XCTAssertEqual(try work.run("flac", ["-dc"] + raw + ["skip.flac"]), pcm.dropFirst(10))
      let unknown = try work.run("flac", raw + mono + ["-c", "-"], input: pcm)
      XCTAssertEqual(try FLACMetadata(Array(unknown)).streamInfo.totalSamples, 0)
      try unknown.write(to: work.file("unknown.flac"))
      let format = try PCMFormat(sampleRate: 44100, channels: 1, bitsPerSample: 8)
      let audio = try readRaw(Array(pcm), format: format, little: false, signed: true)
      let piped = try work.run("flac", ["-dcs", "-"], input: unknown)
      XCTAssertEqual(piped[4..<8], Data(repeating: 0, count: 4))
      XCTAssertEqual(piped[40..<44], Data(repeating: 0, count: 4))
      XCTAssertEqual(piped.dropFirst(44), Data(pcm.map { $0 ^ 0x80 }))
      XCTAssertTrue(try work.run("flac", ["-dcsw", "-"], input: unknown, success: false).isEmpty)
      for kind in ["wav", "aiff"] {
        try work.run("flac", ["-d", "-o", "out." + kind, "unknown.flac"])
        XCTAssertEqual(
          try Data(contentsOf: work.file("out." + kind)), Data(try writePCMFile(audio, kind: kind)))
      }
    }

    func testMultiFileEncodeDecode() throws {
      let work = try CommandTestDirectory()
      defer { try? FileManager.default.removeItem(at: work.url) }
      let wide = ["--sample-rate=44100", "--bps=16", "--channels=2", "--no-padding"]
      let format = try PCMFormat(sampleRate: 44100, channels: 2, bitsPerSample: 16)
      let extended = ProcessInfo.processInfo.environment["FLAC_SWIFT_TEST_LEVEL"] != nil
      let count = extended ? 49152 : 577
      let samples = (0..<count * 2).map { Int32(Int16(truncatingIfNeeded: $0 * 813)) }
      let audio = PCMAudio(format: format, samples: samples)
      for kind in ["raw", "wav", "aiff", "flac"] {
        let input: Data
        switch kind {
        case "raw": input = Data(writeRaw(audio, little: false, signed: true))
        case "flac": input = try Data(FLACEncoder.encode(samples, format: format))
        default: input = try Data(writePCMFile(audio, kind: kind))
        }
        for flags in [
          [], ["-V"], ["--ogg"], ["-V", "--ogg"], ["-V", "--ogg", "--serial-number=321"],
        ] {
          let ext = flags.contains("--ogg") ? "oga" : "flac"
          let stems = ["file0", "file1", "file2"]
          let inputs = stems.map { $0 + "." + kind }
          for file in inputs { try input.write(to: work.file(file)) }
          try work.run("flac", ["-f"] + flags + (kind == "raw" ? raw + wide : []) + inputs)
          let files = stems.map { $0 + "." + ext }
          let outputOptions = kind == "raw" ? raw : kind == "aiff" ? ["--force-aiff-format"] : []
          try work.run("flac", ["-df"] + outputOptions + files)
          for stem in stems {
            if kind == "flac" {
              let wav = Array(try Data(contentsOf: work.file(stem + ".wav")))
              XCTAssertEqual(try readPCMFile(wav).samples, samples)
            } else {
              XCTAssertEqual(try Data(contentsOf: work.file(stem + "." + kind)), input)
            }
          }
        }
      }
    }

    func testSeekExtremes() throws {
      let work = try CommandTestDirectory()
      defer { try? FileManager.default.removeItem(at: work.url) }
      let extended = ProcessInfo.processInfo.environment["FLAC_SWIFT_TEST_LEVEL"] != nil
      let count = extended ? 393216 : 2305
      let pcm = Data((0..<(4 * count)).map { UInt8(truncatingIfNeeded: $0 * 139 + $0 / 23) })
      try pcm.write(to: work.file("noise.raw"))
      try work.run(
        "flac",
        raw + [
          "-V", "-b576", "--no-padding", "--channels=2", "--bps=16",
          "--sample-rate=44100", "noise.raw",
        ])
      for skip in [0, count - 2, count - 1] {
        let output = try work.run("flac", raw + ["-dc", "--skip=\(skip)", "noise.flac"])
        XCTAssertEqual(output, pcm.dropFirst(4 * skip))
      }
    }

    func testTotalSampleCountBoundaries() throws {
      let work = try CommandTestDirectory()
      defer { try? FileManager.default.removeItem(at: work.url) }
      let level = Int(ProcessInfo.processInfo.environment["FLAC_SWIFT_TEST_LEVEL"] ?? "") ?? 0
      let boundary: UInt64 = level > 1 ? 1 << 36 : 16384
      for count in [boundary - 1, boundary, boundary + 1] {
        let pipe = Pipe()
        let source = Process()
        source.executableURL = URL(fileURLWithPath: "/usr/bin/head")
        source.arguments = ["-c", String(count), "/dev/zero"]
        source.standardOutput = pipe
        let encode = Process()
        encode.executableURL = work.bin.appendingPathComponent("flac")
        encode.arguments =
          raw + [
            "--force", "--verify", "--sample-rate=96000", "-b16384",
            "--channels=1", "--bps=8", "-o", work.file("big.flac").path, "-",
          ]
        encode.standardInput = pipe
        try encode.run()
        do { try source.run() } catch {
          encode.terminate()
          encode.waitUntilExit()
          throw error
        }
        try pipe.fileHandleForWriting.close()
        try pipe.fileHandleForReading.close()
        source.waitUntilExit()
        encode.waitUntilExit()
        XCTAssertEqual(source.terminationStatus, 0)
        XCTAssertEqual(encode.terminationStatus, 0)
        try work.run("flac", ["-t", "big.flac"])
        let stored = try work.run("metaflac", ["--show-total-samples", "big.flac"])
        XCTAssertEqual(String(decoding: stored, as: UTF8.self), "\(count < 1 << 36 ? count : 0)\n")
      }
    }

    func testMinimumBitrateAndThreadCounts() throws {
      let work = try CommandTestDirectory()
      defer { try? FileManager.default.removeItem(at: work.url) }
      let source = work.fixtures.appendingPathComponent("transcode/input-VA.flac").path
      try work.run(
        "flac",
        ["-f", "--no-padding", "--no-seektable", "--limit-min-bitrate", "-o", "out.flac", source])
      XCTAssertGreaterThanOrEqual(try Data(contentsOf: work.file("out.flac")).count, 1022)
      let pcm = Data((0..<65536).map { UInt8(truncatingIfNeeded: $0 * 139 + $0 / 127) })
      try pcm.write(to: work.file("source.raw"))
      var expected: Data?
      for count in [1, 2, 3, 4, 5, 6, 7, 8, 15, 16, 32, 63, 64] {
        try work.run(
          "flac", ["-fV", "--threads=\(count)"] + raw + mono + ["-o", "out.flac", "source.raw"])
        let encoded = try Data(contentsOf: work.file("out.flac"))
        if let expected { XCTAssertEqual(encoded, expected) } else { expected = encoded }
        XCTAssertEqual(try work.run("flac", ["-dc"] + raw + ["out.flac"]), pcm)
      }
    }
  }
#endif
