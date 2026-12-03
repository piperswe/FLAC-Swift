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
