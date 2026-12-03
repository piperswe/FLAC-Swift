import FLAC
import FLACToolSupport
import XCTest

final class CueTests: XCTestCase {
  func testGrabbagCases() throws {
    let root = try XCTUnwrap(Bundle.module.resourceURL).appendingPathComponent("Fixtures/cuesheets")
    let log = try String(contentsOf: root.appendingPathComponent("cuesheet.ok"), encoding: .utf8)
      .components(separatedBy: "\n")
    for (i, line) in log.enumerated()
    where line.hasPrefix("NEGATIVE ") || line.hasPrefix("POSITIVE ") {
      let name = String(try XCTUnwrap(line.split(separator: "/").last))
      let text = try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)
      func parse(_ s: String) throws -> FLAC.CueSheet {
        try readCueSheet(s, sampleRate: 44100, cd: true, leadOut: 211_680_000)
      }
      if line.hasPrefix("POSITIVE") {
        let cue = try parse(text)
        XCTAssertEqual(try parse(writeCueSheet(cue, fileReference: "\"test.wav\" WAVE")), cue, name)
      } else {
        XCTAssertThrowsError(try parse(text), name) { thrown in
          guard let e = thrown as? CueTextError else { return XCTFail("\(name): \(thrown)") }
          XCTAssertEqual("pass1: parse error, line \(e.line): \"\(e.message)\"", log[i + 1], name)
        }
      }
    }
  }
}

extension CueTests {
  func testGrabbagPictures() throws {
    let root = try XCTUnwrap(Bundle.module.resourceURL).appendingPathComponent("Fixtures")
    let log = try String(
      contentsOf: root.appendingPathComponent("pictures/picture.ok"), encoding: .utf8)
    let sizes = [
      "0.gif": [24, 24, 24, 2], "1.gif": [12, 8, 24, 256], "2.gif": [16, 14, 24, 128],
      "0.jpg": [30, 20, 8, 0], "4.jpg": [31, 47, 24, 0], "0.png": [30, 20, 8, 0],
      "1.png": [30, 20, 8, 0], "2.png": [30, 20, 24, 7], "3.png": [30, 20, 24, 7],
      "4.png": [31, 47, 24, 0], "5.png": [31, 47, 24, 0], "6.png": [31, 47, 24, 23],
      "7.png": [31, 47, 24, 23], "8.png": [32, 32, 32, 0],
    ]
    for line in log.components(separatedBy: "\n") where line.hasPrefix("testing ") {
      let spec = line.components(separatedBy: "\"")[1]
      func parse() throws -> FLAC.Picture {
        try readPicture(spec) { Array(try Data(contentsOf: root.appendingPathComponent($0))) }
      }
      if line.contains("failed as expected") {
        XCTAssertThrowsError(try parse(), spec)
        continue
      }
      let picture = try parse()
      let file = String(spec.components(separatedBy: "|").last!.split(separator: "/").last!)
      let expected =
        spec.contains("320x240x3/2") ? [320, 240, 3, 2] : sizes[file] ?? [320, 240, 9, 0]
      XCTAssertEqual(
        [picture.width, picture.height, picture.depth, picture.colors].map(Int.init), expected, spec
      )
    }
  }
}
