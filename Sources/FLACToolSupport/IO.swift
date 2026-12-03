import FLAC
import Foundation

public func readBytes(_ path: String) throws -> [UInt8] {
  if path == "-" { return Array(try FileHandle.standardInput.readToEnd() ?? Data()) }
  return Array(try Data(contentsOf: URL(fileURLWithPath: path)))
}
public func writeBytes(_ bytes: [UInt8], to path: String, force: Bool) throws {
  if path == "-" {
    try FileHandle.standardOutput.write(contentsOf: Data(bytes))
    return
  }
  let url = URL(fileURLWithPath: path)
  if !force {
    try Data(bytes).write(to: url, options: .withoutOverwriting)
  } else {
    try Data(bytes).write(to: url, options: .atomic)
  }
}

/// Parses a Vorbis field assignment, preserving embedded newlines in file-backed values.
public func vorbisTag(_ assignment: String, fromFile: Bool = false) throws -> String {
  guard let split = assignment.firstIndex(of: "="), split != assignment.startIndex,
    assignment[..<split].utf8.allSatisfy({ (0x20...0x7d).contains($0) })
  else {
    throw FLACError.invalid("Vorbis comment field name")
  }
  guard fromFile else { return assignment }
  let url = URL(fileURLWithPath: String(assignment[assignment.index(after: split)...]))
  let file = try FileHandle(forReadingFrom: url)
  defer { try? file.close() }
  let limit = 0x100000
  var data = Data()
  while let chunk = try file.read(upToCount: limit - data.count), !chunk.isEmpty {
    data.append(chunk)
    guard data.count < limit else { throw FLACError.invalid("tag file too large") }
  }
  guard !data.contains(0), let value = String(data: data, encoding: .utf8) else {
    throw FLACError.invalid("tag file contents")
  }
  return String(assignment[...split]) + value
}
