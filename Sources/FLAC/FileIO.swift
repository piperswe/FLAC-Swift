import Foundation

/// Release temporary Objective-C file buffers at a streaming I/O boundary.
package func withFileIOPool<T>(_ body: () throws -> T) rethrows -> T {
  #if canImport(ObjectiveC)
    return try autoreleasepool(invoking: body)
  #else
    return try body()
  #endif
}

extension FileHandle {
  package func readChunks(
    ofSize size: Int = 65_536, byteCount: Int? = nil, _ consume: (Data) throws -> Void
  ) throws {
    var remaining = byteCount
    while remaining != 0 {
      let limit = min(size, remaining ?? size)
      let count = try withFileIOPool {
        guard let data = try read(upToCount: limit), !data.isEmpty else { return 0 }
        try consume(data)
        return data.count
      }
      guard count > 0 else {
        if remaining != nil { throw FLACError.truncated }
        return
      }
      if let bytes = remaining { remaining = bytes - count }
    }
  }
}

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
