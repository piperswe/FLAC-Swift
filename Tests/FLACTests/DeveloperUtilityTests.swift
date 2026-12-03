#if os(macOS) || os(Linux)
  import Foundation
  import XCTest

  final class DeveloperUtilityTests: XCTestCase {
    func testTimerOutputAndCommandErrors() throws {
      let work = try CommandTestDirectory()
      defer { try? FileManager.default.removeItem(at: work.url) }
      let usage = "usage: flactimer [-1 | -2 | -o outputfile] command\n"
      for args in [[], ["-h"]] {
        XCTAssertTrue(try work.run("flactimer", args).isEmpty)
        XCTAssertEqual(try String(contentsOf: work.file("stderr"), encoding: .utf8), usage)
      }
      for flag in ["-1", "-2", "/1", "/2"] {
        let output = try work.run("flactimer", [flag, "false"])
        XCTAssertTrue(String(decoding: output, as: UTF8.self).contains("Global Time  = "))
        XCTAssertEqual(try Data(contentsOf: work.file("stderr")), Data())
      }
      XCTAssertEqual(
        try work.run("flactimer", ["-1", "missing-flac-test-command"], success: false),
        Data("ERROR running command\n".utf8))
      try work.run("flactimer", ["-o", "report"], success: false)
      XCTAssertEqual(try String(contentsOf: work.file("report"), encoding: .utf8), "ERROR, no command!\n\n" + usage)
      try work.run("flactimer", ["-o", "report", "/bin/echo", "two words"])
      XCTAssertTrue(try String(contentsOf: work.file("report"), encoding: .utf8).contains("Process Time = "))
    }

    func testDiffLocatesShortFinalFrame() throws {
      let work = try CommandTestDirectory()
      defer { try? FileManager.default.removeItem(at: work.url) }
      let flags = [
        "-0", "-b", "64", "-cs", "--force-raw-format", "--channels=1", "--bps=8",
        "--endian=little", "--sign=signed", "--sample-rate=44100", "--no-padding", "--no-seektable", "-",
      ]
      var raw = Data(repeating: 0, count: 135)
      for i in raw.indices { raw[i] = UInt8(i) }
      try work.run("flac", flags, input: raw).write(to: work.file("first.flac"))
      raw[134] = 42
      try work.run("flac", flags, input: raw).write(to: work.file("second.flac"))
      let diff = try work.run("flacdiff", ["first.flac", "second.flac"])
      let lines = String(decoding: diff, as: UTF8.self).split(separator: "\n")
      XCTAssertEqual(lines.count, 3)
      XCTAssertEqual(lines.filter { $0.hasSuffix("blocksize=7 sample#128 frame#2") }.count, 2)
      try work.run("flacdiff", ["first.flac", "first.flac"], success: false)
      XCTAssertEqual(try String(contentsOf: work.file("stderr"), encoding: .utf8), "ERROR: files are identical\n")
      try work.run("flacdiff", ["missing", "first.flac"], success: false)
      XCTAssertEqual(try String(contentsOf: work.file("stderr"), encoding: .utf8), "ERROR: opening missing for reading\n")
    }
  }
#endif
