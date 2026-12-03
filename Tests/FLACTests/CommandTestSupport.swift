#if os(macOS) || os(Linux)
  import Foundation
  import XCTest

  struct CommandTestError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
  }
  struct CommandTestDirectory {
    let url: URL
    let bin: URL
    let fixtures: URL
    init() throws {
      url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      fixtures = try XCTUnwrap(Bundle.module.resourceURL).appendingPathComponent("Fixtures")
      var candidate = Bundle.module.bundleURL.deletingLastPathComponent()
      while !FileManager.default.isExecutableFile(
        atPath: candidate.appendingPathComponent("metaflac").path)
      {
        let parent = candidate.deletingLastPathComponent()
        guard parent.path != candidate.path && !parent.path.isEmpty else {
          throw CommandTestError("cannot find SwiftPM tools next to tests")
        }
        candidate = parent
      }
      bin = candidate
      try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    func file(_ name: String) -> URL { url.appendingPathComponent(name) }
    @discardableResult
    func run(_ tool: String, _ args: [String], input: Data = Data(), success: Bool = true) throws
      -> Data
    {
      let process = Process()
      process.executableURL = bin.appendingPathComponent(tool)
      process.arguments = args
      process.currentDirectoryURL = url
      try input.write(to: file("stdin"))
      try Data().write(to: file("stdout"))
      try Data().write(to: file("stderr"))
      let stdin = try FileHandle(forReadingFrom: file("stdin"))
      let stdout = try FileHandle(forWritingTo: file("stdout"))
      let stderr = try FileHandle(forWritingTo: file("stderr"))
      defer {
        try? stdin.close()
        try? stdout.close()
        try? stderr.close()
      }
      process.standardInput = stdin
      process.standardOutput = stdout
      process.standardError = stderr
      try process.run()
      process.waitUntilExit()
      if process.terminationReason != .exit || (process.terminationStatus == 0) != success {
        throw CommandTestError(
          "\(tool) \(args.joined(separator:" ")): exit \(process.terminationStatus) "
            + String(decoding: try Data(contentsOf: file("stderr")), as: UTF8.self))
      }
      return try Data(contentsOf: file("stdout"))
    }
  }
#endif
