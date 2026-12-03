// Cuesheet syntax from grabbag, FLAC 1.5.0. See COPYING.GPL.
import FLAC
import Foundation

public struct CueTextError: Error, CustomStringConvertible {
  public let line: Int
  public let message: String
  public var description: String { "line \(line): \(message)" }
}

public func readCueSheet(_ text: String, sampleRate: Int, cd: Bool, leadOut: UInt64) throws
  -> CueSheet
{
  var result = CueSheet(leadIn: cd ? 88200 : 0, isCD: cd, tracks: [])
  var leadNumber: UInt8?
  var hasFlags = false
  var lineNumber = 0
  var lastOffset: UInt64?
  func error(_ message: String) -> CueTextError { CueTextError(line: lineNumber, message: message) }
  func checkTrack() throws {
    guard let track = result.tracks.last else { return }
    guard !track.indices.isEmpty && (!cd || track.indices.contains(where: { $0.number == 1 }))
    else {
      throw error(
        cd
          ? "previous TRACK must specify at least one INDEX 01"
          : "previous TRACK must specify at least one INDEX")
    }
  }
  func offset(_ value: String) throws -> UInt64 {
    let p = value.components(separatedBy: ":")
    if p.count == 3, let m = UInt32(p[0]), let s = UInt8(p[1]), let f = UInt8(p[2]), s < 60, f < 75
    {
      let frames = (UInt64(m) * 60 + UInt64(s)) * 75 + UInt64(f)
      guard frames == 0 || sampleRate % 75 == 0 else {
        throw error(
          "illegal INDEX offset (MM:SS:FF form not allowed if sample rate is not a multiple of 75)")
      }
      let (sample, overflow) = frames.multipliedReportingOverflow(by: UInt64(sampleRate / 75))
      guard !overflow else { throw error("illegal INDEX offset") }
      return sample
    }
    guard !cd else { throw error("illegal INDEX offset (not of the form MM:SS:FF)") }
    if p.count == 2, let m = UInt32(p[0]), let s = Double(p[1]), s >= 0, s < 60 {
      let n = (Double(m) * 60 + s) * Double(sampleRate)
      if n < Double(UInt64.max) { return UInt64(n) }
    }
    guard let n = UInt64(value) else { throw error("illegal INDEX offset") }
    return n
  }
  guard sampleRate > 0, !cd || sampleRate == 44100 else {
    throw error("invalid cuesheet sample rate")
  }
  var lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
  if lines.last == "" { lines.removeLast() }
  for line in lines {
    lineNumber += 1
    guard line.utf8.count < 4095 else { throw error("line too long") }
    let fields = line.split(whereSeparator: \.isWhitespace).map {
      String($0).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
    }
    guard let verb = fields.first?.uppercased() else { continue }
    func field(_ index: Int, _ missing: String) throws -> String {
      guard fields.indices.contains(index) else { throw error(missing) }
      return fields[index]
    }
    let i = result.tracks.count - 1
    switch verb {
    case "CATALOG":
      guard result.catalog.isEmpty else { throw error("found multiple CATALOG commands") }
      let v = Array(try field(1, "CATALOG is missing catalog number").utf8)
      guard v.count <= 128 else { throw error("CATALOG number is too long") }
      guard !cd || (v.count == 13 && v.allSatisfy({ (48...57).contains($0) })) else {
        throw error("CD-DA CATALOG number must be 13 decimal digits")
      }
      result.catalog = v
    case "TRACK":
      try checkTrack()
      let value = try field(1, "TRACK is missing track number")
      guard let n = Int(value), n >= 0 else { throw error("TRACK has invalid track number") }
      guard n > 0 else { throw error("TRACK number must be greater than 0") }
      guard !cd || n <= 99 else {
        throw error("CD-DA TRACK number must be between 1 and 99, inclusive")
      }
      guard n < 255 else {
        throw error(
          n == 255
            ? "TRACK number 255 is reserved for the lead-out"
            : "TRACK number must be between 1 and 254, inclusive")
      }
      guard !cd || i < 0 || Int(result.tracks[i].number) + 1 == n else {
        throw error("CD-DA TRACK numbers must be sequential")
      }
      let type = try field(2, "TRACK is missing a track type after the track number")
      result.tracks.append(.init(offset: 0, number: UInt8(n), isData: type.uppercased() != "AUDIO"))
      hasFlags = false
    case "FLAGS":
      guard !hasFlags else { throw error("found multiple FLAGS commands") }
      guard i >= 0 && result.tracks[i].indices.isEmpty else {
        throw error("FLAGS command must come after TRACK but before INDEX")
      }
      result.tracks[i].preEmphasis = fields.dropFirst().contains { $0.uppercased() == "PRE" }
      hasFlags = true
    case "ISRC":
      guard i < 0 || result.tracks[i].isrc.isEmpty else {
        throw error("found multiple ISRC commands")
      }
      guard i >= 0 && result.tracks[i].indices.isEmpty else {
        throw error("ISRC command must come after TRACK but before INDEX")
      }
      let v = Array(try field(1, "ISRC is missing ISRC number").utf8.filter { $0 != 45 })
      guard v.count == 12,
        v.prefix(5).allSatisfy({ (65...90).contains($0) || (48...57).contains($0) }),
        v.suffix(7).allSatisfy({ (48...57).contains($0) })
      else { throw error("invalid ISRC number") }
      result.tracks[i].isrc = v
    case "INDEX":
      guard i >= 0 else { throw error("found INDEX before any TRACK") }
      let value = try field(1, "INDEX is missing index number")
      guard let n = Int(value), n >= 0 else { throw error("INDEX has invalid index number") }
      if let previous = result.tracks[i].indices.last {
        guard n == Int(previous.number) + 1 else { throw error("INDEX numbers must be sequential") }
      } else if n > 1 {
        throw error("first INDEX number of a TRACK must be 0 or 1")
      }
      guard !cd || n <= 99 else {
        throw error("CD-DA INDEX number must be between 0 and 99, inclusive")
      }
      guard let number = UInt8(exactly: n) else { throw error("INDEX has invalid index number") }
      let sample = try offset(field(2, "INDEX is missing an offset after the index number"))
      if cd {
        if let lastOffset {
          guard sample > lastOffset else {
            throw error("CD-DA INDEX offsets must increase in time")
          }
        } else if sample != 0 {
          throw error("first INDEX of first TRACK must have an offset of 00:00:00")
        }
      }
      if result.tracks[i].indices.isEmpty { result.tracks[i].offset = sample }
      guard sample >= result.tracks[i].offset else { throw error("illegal INDEX offset") }
      result.tracks[i].indices.append(
        .init(offset: sample - result.tracks[i].offset, number: number))
      lastOffset = sample
    case "REM" where fields.dropFirst().first == "FLAC__lead-in":
      let v = try field(2, "FLAC__lead-in is missing offset")
      guard let n = UInt64(v) else { throw error("illegal FLAC__lead-in offset") }
      guard !cd || n % 588 == 0 else {
        throw error("illegal CD-DA FLAC__lead-in offset, must be even multiple of 588 samples")
      }
      result.leadIn = n
    case "REM" where fields.dropFirst().first == "FLAC__lead-out":
      guard leadNumber == nil else { throw error("multiple FLAC__lead-out commands") }
      let v = try field(2, "FLAC__lead-out is missing track number")
      guard let n = UInt8(v) else { throw error("illegal FLAC__lead-out track number") }
      let sample = try field(3, "FLAC__lead-out is missing offset")
      guard let o = UInt64(sample) else { throw error("illegal FLAC__lead-out offset") }
      guard o == leadOut else {
        throw error("FLAC__lead-out offset does not match end-of-stream offset")
      }
      leadNumber = n
    default: break
    }
  }
  guard !result.tracks.isEmpty else { throw error("there must be at least one TRACK command") }
  try checkTrack()
  result.tracks.append(.init(offset: leadOut, number: leadNumber ?? (cd ? 170 : 255)))
  return result
}
public func writeCueSheet(_ sheet: CueSheet, fileReference: String) throws -> String {
  guard let last = sheet.tracks.last else { throw FLACError.invalid("missing lead-out track") }
  var lines: [String] = []
  if !sheet.catalog.isEmpty {
    lines.append("CATALOG " + String(decoding: sheet.catalog, as: UTF8.self))
  }
  lines.append("FILE " + fileReference)
  for t in sheet.tracks.dropLast() {
    lines.append(String(format: "  TRACK %02u ", t.number) + (t.isData ? "DATA" : "AUDIO"))
    if t.preEmphasis { lines.append("    FLAGS PRE") }
    if !t.isrc.isEmpty { lines.append("    ISRC " + String(decoding: t.isrc, as: UTF8.self)) }
    for i in t.indices {
      let (sample, overflow) = t.offset.addingReportingOverflow(i.offset)
      guard !overflow else { throw FLACError.invalid("index offset") }
      let f = sample / 588
      lines.append(
        String(format: "    INDEX %02u ", i.number)
          + (sheet.isCD
            ? String(format: "%02llu:%02llu:%02llu", f / 4500, f / 75 % 60, f % 75)
            : String(sample)))
    }
  }
  lines += [
    "REM FLAC__lead-in \(sheet.leadIn)", "REM FLAC__lead-out \(last.number) \(last.offset)",
  ]
  return lines.joined(separator: "\n") + "\n"
}
