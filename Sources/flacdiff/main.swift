// flacdiff, ported from FLAC 1.5.0. See COPYING.GPL.
import FLAC
import Foundation

private func frame(at offset: Int, in url: URL) throws -> (Int, Int, UInt64, Int) {
  enum Found: Error { case frame }
  var position = 0
  var previous = 0
  var sample: UInt64 = 0
  var count = 0
  var frameIndex = 0
  let decoder = FLACDecoder(onMetadata: { position = $0.audioOffset }) { frame in
    if position + frame.encodedByteCount > offset {
      count = frame.sampleCount
      throw Found.frame
    }
    position += frame.encodedByteCount
    previous = position
    frameIndex += 1
    sample += UInt64(frame.sampleCount)
  }
  let input = try FileHandle(forReadingFrom: url)
  defer { try? input.close() }
  do {
    while let data = try input.read(upToCount: 65536), !data.isEmpty {
      try decoder.feed(Array(data))
    }
    try decoder.finish()
  } catch Found.frame { return (previous, count, sample, frameIndex) }
  throw FLACError.invalid("no frame at byte \(offset)")
}
let args = Array(CommandLine.arguments.dropFirst())
let usage = "usage: flacdiff flacfile1 flacfile2"
if args.first == "-h" {
  print(usage)
  exit(0)
}
guard args.count == 2 else {
  FileHandle.standardError.write(Data((usage + "\n").utf8))
  exit(255)
}
do {
  let urls = args.map { URL(fileURLWithPath: $0) }
  let files = try urls.enumerated().map { i, url in
    do { return try FileHandle(forReadingFrom: url) }
    catch { throw FLACError.invalid("opening \(args[i]) for reading") }
  }
  defer { files.forEach { try? $0.close() } }
  var offset = 0
  while true {
    let a = try files[0].read(upToCount: 65536) ?? Data()
    let b = try files[1].read(upToCount: 65536) ?? Data()
    if let delta = zip(a, b).firstIndexOfDifference {
      offset += delta
      break
    }
    if a.count != b.count {
      offset += min(a.count, b.count)
      break
    }
    if a.isEmpty { throw FLACError.invalid("files are identical") }
    offset += a.count
  }
  print("got diff offset = \(offset)")
  for (i, url) in urls.enumerated() {
    let (pos, size, sample, number) = try frame(at: offset, in: url)
    print("pos\(i+1) = \(pos)  blocksize=\(size) sample#\(sample) frame#\(number)")
  }
} catch FLACError.invalid(let reason) {
  FileHandle.standardError.write(Data("ERROR: \(reason)\n".utf8))
  exit(1)
} catch {
  FileHandle.standardError.write(Data("ERROR: \(error)\n".utf8))
  exit(1)
}

extension Sequence where Element == (UInt8, UInt8) {
  fileprivate var firstIndexOfDifference: Int? {
    enumerated().first { $0.element.0 != $0.element.1 }?.offset
  }
}
