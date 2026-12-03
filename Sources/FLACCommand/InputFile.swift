// File metadata and same-file handling for the FLAC 1.5.0 command. See COPYING.GPL.
import Foundation

final class InputFile {
  let path: String
  private let original: stat
  private var replacingInput = false

  init?(_ path: String) {
    guard path != "-" else { return nil }
    var attributes = stat()
    guard stat(path, &attributes) == 0 else { return nil }
    self.path = path
    original = attributes
  }

  private func isOriginal(_ name: String) -> Bool {
    var attributes = stat()
    return stat(name, &attributes) == 0
      && attributes.st_dev == original.st_dev && attributes.st_ino == original.st_ino
  }

  func willWrite(to output: String) {
    replacingInput = output != "-" && isOriginal(output)
  }

  func finish(output: String, preserve: Bool, delete: Bool) throws {
    if preserve && output != "-" {
      #if os(Linux)
        let access = original.st_atim
        let modified = original.st_mtim
      #else
        let access = original.st_atimespec
        let modified = original.st_mtimespec
      #endif
      // grabbag copies mode and whole-second timestamps on desktop POSIX hosts.
      var times = [timespec(tv_sec: access.tv_sec, tv_nsec: 0), timespec(tv_sec: modified.tv_sec, tv_nsec: 0)]
      _ = chmod(output, original.st_mode & 0o7777)
      _ = utimensat(AT_FDCWD, output, &times, 0)
    }
    if delete && !replacingInput && isOriginal(path) {
      try FileManager.default.removeItem(atPath: path)
    }
  }
}
