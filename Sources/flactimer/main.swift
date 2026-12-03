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
  let usage = "usage: flactimer [-1 | -2 | -o outputfile] command"
  if args.first == "-h" {
    print(usage)
    exit(0)
  }
  var out = FileHandle.standardError
  do {
    switch args.first {
    case "-1", "/1":
      out = .standardOutput
      args.removeFirst()
    case "-2", "/2": args.removeFirst()
    case "-o":
      guard args.count >= 3 else { throw CocoaError(.fileReadInvalidFileName) }
      let url = URL(fileURLWithPath: args[1])
      try Data().write(to: url)
      out = try FileHandle(forWritingTo: url)
      args.removeFirst(2)
    default: break
    }
    guard !args.isEmpty else {
      FileHandle.standardError.write(Data((usage + "\n").utf8))
      exit(1)
    }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = args
    let before = childUsage()
    let start = DispatchTime.now().uptimeNanoseconds
    try process.run()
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
    FileHandle.standardError.write(Data("flactimer: \(error)\n".utf8))
    exit(1)
  }
#else
  print("flactimer requires a desktop process environment")
#endif
