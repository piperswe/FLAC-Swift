#if os(macOS) || os(Linux)
  import XCTest
  import Foundation
  import FLAC

  final class MetadataCommandTests: XCTestCase {
    func testMergedPaddingLengthLimit() throws {
      let work = try CommandTestDirectory()
      defer { try? FileManager.default.removeItem(at: work.url) }
      let format = try PCMFormat(sampleRate: 44100, channels: 1, bitsPerSample: 8)
      let encoded = try FLACEncoder.encode([0, 1, 2], format: format)
      var header = try FLACMetadata(encoded)
      let frames = encoded[header.audioOffset...]
      header.blocks = [.padding(0xffffff), .padding(10)]
      let input = try Data(header.encoded() + frames)
      let url = work.file("padding.flac")
      for command in ["--merge-padding", "--sort-padding", "--set-tag=T=1"] {
        try input.write(to: url)
        try work.run("metaflac", [command, "padding.flac"])
        let result = Array(try Data(contentsOf: url))
        let metadata = try FLACMetadata(result)
        // FLAC 1.5.0 caps padding after any adjustment for newly written comments.
        XCTAssertEqual(
          metadata.blocks.last, .padding(command == "--set-tag=T=1" ? 16_777_178 : 0xffffff))
        XCTAssertEqual(metadata.blocks.filter { $0.type == 1 }.count, 1)
        XCTAssertEqual(result[metadata.audioOffset...], frames)
      }
    }

    func testFileArgumentsAndStreamInfoEdits() throws {
      let work = try CommandTestDirectory()
      defer { try? FileManager.default.removeItem(at: work.url) }
      let input = "input.flac"
      let url = work.file(input)
      let format = try PCMFormat(sampleRate: 44100, channels: 1, bitsPerSample: 16)
      let original = try FLACEncoder.encode([1, 2, -3, 4], format: format)
      try Data(original).write(to: url)
      try Data("one\ntwo\n".utf8).write(to: work.file("lyrics"))
      try work.run("metaflac", ["--set-tag-from-file", "LYRICS=lyrics", input])
      XCTAssertEqual(
        try work.run("metaflac", ["--show-tag=LYRICS", input]), Data("LYRICS=one\ntwo\n\n".utf8))
      try Data([65, 0, 66]).write(to: work.file("lyrics"))
      try work.run("metaflac", ["--set-tag-from-file=TEST=lyrics", input], success: false)
      try work.run("metaflac", ["--set-tag=履歴=bad", input], success: false)
      let block = MetadataBlock.application(id: 0x4142_4344, data: [1, 2, 3])
      try Data(block.serialized(last: true)).write(to: work.file("block"))
      try work.run("metaflac", ["--append", "--from-file=block", input])
      XCTAssertTrue(try FLACMetadata(file: url).blocks.contains(block))
      let digest = "0123456789abcdef0123456789abcdef"
      let fields = [
        ("min-blocksize", "512"), ("max-blocksize", "4096"), ("min-framesize", "6"),
        ("max-framesize", "1024"), ("total-samples", "768"), ("sample-rate", "8000"),
        ("channels", "2"), ("bps", "8"), ("md5sum", digest),
      ]
      try work.run("metaflac", fields.map { "--set-" + $0.0 + "=" + $0.1 } + [input])
      XCTAssertEqual(
        String(
          decoding: try work.run("metaflac", fields.map { "--show-" + $0.0 } + [input]),
          as: UTF8.self),
        fields.map { $0.1 + "\n" }.joined())
      let updated = Array(try Data(contentsOf: url))
      XCTAssertEqual(
        original[try FLACMetadata(original).audioOffset...],
        updated[try FLACMetadata(updated).audioOffset...])
      for flag in [
        "--set-min-blocksize=-1", "--set-max-framesize=16777216", "--set-md5sum=xyz",
        "--set-bps=33",
      ] {
        try work.run("metaflac", [flag, input], success: false)
        XCTAssertEqual(Array(try Data(contentsOf: url)), updated)
      }
    }

    func testReleaseCases00Through67() throws {
      let work = try CommandTestDirectory()
      defer { try? FileManager.default.removeItem(at: work.url) }
      let inputs = work.fixtures.appendingPathComponent("metaflac")
      let file = "metaflac.flac"
      let secondary = "out.flac"
      try work.run(
        "flac",
        [
          "-0", "-f", "-V", "--input-size=80000", "--force-raw-format", "--endian=big",
          "--sign=signed", "--channels=1", "--bps=8", "--sample-rate=8000", "-o", file, "-",
        ], input: Data(repeating: 0, count: 80000))
      func change(_ args: [String], stdin: Data = Data()) throws {
        try work.run("metaflac", args, input: stdin)
        try FLACDecoder.decode(file: work.file(file)) { _ in }
      }
      func useCopy() throws {
        try FileManager.default.removeItem(at: work.file(file))
        try FileManager.default.moveItem(at: work.file(secondary), to: work.file(file))
      }
      func check(_ id: Int, _ args: [String] = ["--list"], raw: Bool = false) throws {
        let expected = try Data(
          contentsOf: inputs.appendingPathComponent(String(format: "case%02d-expect.meta", id)))
        let actual = try work.run("metaflac", args + [file])
        if raw {
          XCTAssertEqual(actual, expected, "case \(id)")
          return
        }
        let lines = String(decoding: actual, as: UTF8.self).components(separatedBy: "\n").filter {
          !$0.hasPrefix("  vendor string: ") && !$0.hasPrefix("  minimum ")
            && !$0.hasPrefix("  maximum ")
            && $0.range(of: "^    [0-9A-Fa-f]{8}: ", options: .regularExpression) == nil
        }.map {
          $0.components(separatedBy: ", stream_offset").first!.replacingOccurrences(
            of: "length:.*", with: "length: XXX", options: .regularExpression)
        }
        XCTAssertEqual(
          lines.joined(separator: "\n"), String(decoding: expected, as: UTF8.self), "case \(id)")
      }
      try check(0)
      try check(
        1,
        [
          "--show-md5sum", "--show-min-blocksize", "--show-max-blocksize", "--show-min-framesize",
          "--show-max-framesize", "--show-sample-rate", "--show-channels", "--show-bps",
          "--show-total-samples",
        ])
      try change(["--preserve-modtime", "--add-padding=12345", file])
      try check(2)
      try change([
        "-o", secondary, "--set-tag=ARTIST=The_artist_formerly_known_as_the_artist...", file,
      ])
      try check(2)
      try change(["--set-tag=ARTIST=The_artist_formerly_known_as_the_artist...", file])
      try check(3)
      try useCopy()
      try check(3)
      try change(["--set-tag=ARTIST=Chuck_Woolery", file])
      try check(4)
      try change(["--set-tag=ARTIST=Vern", file])
      try check(5)
      try change(["--set-tag=TITLE=He_who_smelt_it_dealt_it", file])
      try check(6)
      try check(7, ["--show-vendor-tag", "--show-tag=ARTIST"])
      try change(["--remove-first-tag=ARTIST", file])
      try check(8)
      try change(["--remove-tag=ARTIST", file])
      try check(9)
      try check(10, ["--list", "--block-type=VORBIS_COMMENT"])
      try check(11, ["--list", "--block-number=0"])
      try check(12, ["--list", "--block-number=1,2,999"])
      try check(13, ["--list", "--block-type=VORBIS_COMMENT,PADDING"])
      try check(14, ["--list", "--except-block-type=SEEKTABLE,VORBIS_COMMENT"])
      try check(15, ["--list", "--except-block-type=STREAMINFO"])
      try change(["--add-padding=4321", file, file])
      try check(16)
      try change(["--merge-padding", file])
      try check(17)
      try change(["--add-padding=0", file])
      try check(18)
      try change(["-o", secondary, "--sort-padding", file])
      try check(18)
      try change(["--sort-padding", file])
      try check(19)
      try useCopy()
      try check(19)
      try change(["--add-padding=0", file])
      try check(20)
      try change(["--remove-all-tags", file])
      try check(21)
      try change(["-o", secondary, "--remove", "--block-number=1,99", "--dont-use-padding", file])
      try check(21)
      try change(["--remove", "--block-number=1,99", "--dont-use-padding", file])
      try check(22)
      try useCopy()
      try check(22)
      try change(["-o", secondary, "--remove", "--block-number=99", "--dont-use-padding", file])
      try check(22)
      try change(["--remove", "--block-number=99", "--dont-use-padding", file])
      try check(23)
      try useCopy()
      try check(23)
      try change(["-o", secondary, "--remove", "--block-type=PADDING", file])
      try check(23)
      try change(["--remove", "--block-type=PADDING", file])
      try check(24)
      try useCopy()
      try check(24)
      try change(["-o", secondary, "--remove", "--block-type=PADDING", "--dont-use-padding", file])
      try check(24)
      try change(["--remove", "--block-type=PADDING", "--dont-use-padding", file])
      try check(25)
      try useCopy()
      try check(25)
      try change(["--add-padding=0", file, file])
      try check(26)
      try change(["--remove", "--except-block-type=PADDING", file])
      try check(27)
      try change(["--remove-all", file])
      try check(28)
      try change(["--remove-all", "--dont-use-padding", file])
      try check(29)
      try change(["--remove-all", "--dont-use-padding", file])
      try check(30)
      try change(["--set-tag=f=0123456789abcdefghij", file])
      try check(31)
      try change(["--remove-all-tags", "--set-tag=f=0123456789abcdefghi", file])
      try check(32)
      try change(["--remove-all-tags", "--set-tag=f=0123456789abcde", file])
      try check(33)
      try change(["--remove-all-tags", "--set-tag=f=0", file])
      try check(34)
      try change(["--remove-all-tags", "--set-tag=f=0123456789", file])
      try check(35)
      try change(["--remove-all-tags", "--set-tag=f=0123456789abcdefghi", file])
      try check(36)
      try change(["--remove-all-tags", "--set-tag=f=0123456789", file])
      try check(37)
      try change(["--remove-all-tags", "--set-tag=f=0123456789abcdefghij", file])
      try check(38)
      try change(["--import-tags-from=-", file], stdin: Data("TITLE=Tittle\n".utf8))
      try check(39)
      try Data("artist=Fartist\nartist=artits\n".utf8).write(to: work.file("vc.txt"))
      try change(["--import-tags-from=vc.txt", file])
      try check(40)
      try change(["--add-replay-gain", file])
      try check(41)
      try change(["--remove-replay-gain", file])
      try check(42)
      try change(["--scan-replay-gain", file])
      try check(42)
      try change([
        "--import-cuesheet-from="
          + work.fixtures.appendingPathComponent("cuesheets/good.000.cue").path, file,
      ])
      try check(43)
      try change(["--export-cuesheet-to=first.cue", file])
      try change(["--remove", "--block-type=CUESHEET", file])
      try check(44)
      try change(["--import-cuesheet-from=first.cue", file])
      try check(45)
      try change(["--export-cuesheet-to=second.cue", file])
      XCTAssertEqual(
        try Data(contentsOf: work.file("first.cue")), try Data(contentsOf: work.file("second.cue")))
      let pictures = work.fixtures.appendingPathComponent("pictures")
      var number = 46
      for (format, role, ext, files) in [
        ("gif", "", "gif", [0, 1, 2]), ("jpeg", "4", "jpg", [0, 4]),
        ("png", "5", "png", Array(0...8)),
      ] {
        for i in files {
          let name = "\(i).\(ext)"
          try change([
            "--import-picture-from=\(role)|image/\(format)|\(name)||"
              + pictures.appendingPathComponent(name).path, file,
          ])
          try check(number)
          number += 1
        }
      }
      for (id, name) in [("", "0.gif"), ("--block-number=9", "0.png")] {
        try change((id.isEmpty ? [] : [id]) + ["--export-picture-to=exported", file])
        XCTAssertEqual(
          try Data(contentsOf: work.file("exported")),
          try Data(contentsOf: pictures.appendingPathComponent(name)))
      }
      try change(["--remove", "--block-type=PICTURE", file])
      try check(60)
      try change([
        "--import-picture-from=1|image/png|standard_icon|32x32x24|"
          + pictures.appendingPathComponent("0.png").path, file,
      ])
      try check(61)
      try change([
        "--import-picture-from=2|image/png|icon|64x64x24|"
          + pictures.appendingPathComponent("1.png").path, file,
      ])
      try check(62)
      try change(["--remove-all-tags-except=artist=title", file])
      try check(63)
      try check(64, ["--export-tags-to=-"])
      try check(64, ["--show-all-tags"])
      try work.run(
        "flac",
        [
          inputs.appendingPathComponent("AIFF-ID3.aiff").path, "--keep-foreign-metadata", "-f",
          "-o", file,
        ])
      try check(
        65, ["--list", "--data-format=binary-headerless", "--block-type=APPLICATION:aiff"],
        raw: true)
      let original = try Data(contentsOf: inputs.appendingPathComponent("metaflac.flac.in"))
      try original.write(to: work.file(file))
      try change(["--remove", "--block-type=VORBIS_COMMENT", "--dont-use-padding", file])
      XCTAssertEqual(
        try Data(contentsOf: work.file(file)),
        try Data(contentsOf: inputs.appendingPathComponent("metaflac.flac.ok")))
      try original.write(to: work.file(file))
      try original.write(to: work.file("source.flac"))
      try change(["--remove-all", "--dont-use-padding", file])
      func append(_ select: [String], _ args: [String] = [], success: Bool = true) throws {
        let stream = try work.run(
          "metaflac", ["--list", "--data-format=binary"] + select + ["source.flac"])
        try work.run("metaflac", ["--append"] + args + [file], input: stream, success: success)
      }
      try append([], success: false)
      try append(["--except-block-type=STREAMINFO"], success: false)
      try change(["--add-seekpoint=0", file])
      try append(["--block-type=VORBIS_COMMENT"])
      try append(["--block-type=VORBIS_COMMENT"], success: false)
      let other = ["--except-block-type=STREAMINFO,SEEKTABLE,VORBIS_COMMENT"]
      try append(other)
      try check(66, raw: true)
      try append(other, ["-o", secondary, "--block-number=0"])
      try check(66, raw: true)
      try append(other, ["--block-number=0"])
      try check(67, raw: true)
      try useCopy()
      try check(67, raw: true)
    }
  }
#endif
