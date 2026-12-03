// Desktop port of FLAC 1.5.0 flactimer. See COPYING.GPL.
import Foundation

#if os(Linux)
  import Glibc
#else
  import Darwin
#endif

#if os(macOS) || os(Linux)
  func childUsage() -> (user: Double, kernel: Double) {
    var usage = rusage()
    #if os(Linux)
      getrusage(__rusage_who_t(RUSAGE_CHILDREN.rawValue), &usage)
    #else
      getrusage(RUSAGE_CHILDREN, &usage)
    #endif
    func seconds(_ value: timeval) -> Double {
      Double(value.tv_sec) + Double(value.tv_usec) / 1_000_000
    }
    return (seconds(usage.ru_utime), seconds(usage.ru_stime))
  }
  var args = Array(CommandLine.arguments.dropFirst())
  let usage = "usage: flactimer [-1 | -2 | -o outputfile] command\n"
  var out = FileHandle.standardError
  @MainActor func finish(_ message: String, status: Int32) -> Never {
    out.write(Data(message.utf8))
    exit(status)
  }
  if args.isEmpty || args.first == "-h" { finish(usage, status: 0) }
  do {
    switch args.first {
    case "-1", "/1", "-2", "/2":
      out = .standardOutput
      args.removeFirst()
    case "-o":
      guard args.count >= 2 else { finish(usage, status: 1) }
      let url = URL(fileURLWithPath: args[1])
      do {
        try Data().write(to: url)
        out = try FileHandle(forWritingTo: url)
      } catch { finish("ERROR opening file \(args[1]) for writing\n", status: 1) }
      args.removeFirst(2)
    default: break
    }
    guard let command = args.first else { finish("ERROR, no command!\n\n" + usage, status: 1) }
    let process = Process()
    if command.contains("/") {
      process.executableURL = URL(fileURLWithPath: command)
    } else {
      let path = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"
      let candidates = path.components(separatedBy: ":").map {
        URL(fileURLWithPath: $0.isEmpty ? "." : $0, isDirectory: true).appendingPathComponent(command)
      }
      guard let executable = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) else {
        finish("ERROR running command\n", status: 1)
      }
      process.executableURL = executable
    }
    process.arguments = Array(args.dropFirst())
    let before = childUsage()
    let start = DispatchTime.now().uptimeNanoseconds
    do { try process.run() } catch { finish("ERROR running command\n", status: 1) }
    process.waitUntilExit()
    let wall = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000
    let after = childUsage()
    let kernel = after.kernel - before.kernel
    let user = after.user - before.user
    for (name, time) in [
      ("Kernel Time ", kernel), ("User Time   ", user), ("Process Time", kernel + user),
      ("Global Time ", wall),
    ] {
      let milliseconds = Int(time * 1000)
      let sec = milliseconds / 1000
      let line = String(
        format: "%5d.%03d = %02d:%02d:%02d.%03d = %3d%%\n", sec, milliseconds % 1000, sec / 3600,
        sec / 60 % 60, sec % 60, milliseconds % 1000, Int(100 * time / wall))
      try out.write(contentsOf: Data((name + " =  " + line).utf8))
    }
  } catch {
    finish("flactimer: \(error)\n", status: 1)
  }
#else
  print("flactimer requires a desktop process environment")
#endif
