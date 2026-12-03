import Foundation

/// Keep partial output private until both the writer and close have succeeded.
func replaceFile(at destination: URL, _ body: (FileHandle) throws -> Void) throws {
  let temp = destination.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
  try Data().write(to: temp, options: .withoutOverwriting)
  defer { try? FileManager.default.removeItem(at: temp) }
  let handle = try FileHandle(forWritingTo: temp)
  do {
    try body(handle)
    try handle.synchronize()
    try handle.close()
  } catch {
    try? handle.close()
    throw error
  }
  if let permissions = (try? FileManager.default.attributesOfItem(atPath: destination.path))?[
    .posixPermissions]
  {
    try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: temp.path)
  }
  guard rename(temp.path, destination.path) == 0 else {
    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
  }
}
