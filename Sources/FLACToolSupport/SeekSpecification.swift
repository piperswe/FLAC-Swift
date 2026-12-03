// FLAC 1.5.0 grabbag seek point syntax. See COPYING.GPL.
import FLAC

public func seekTemplate(_ specs: [String], samples: Int, sampleRate: Int) throws -> [SeekPoint] {
  var requested: Set<UInt64> = []
  var placeholders = 0
  for value in specs {
    if value == "X" {
      placeholders += 1
    } else if value.hasSuffix("x"), let count = Int(value.dropLast()), count > 0,
      count <= 0xffffff / 18
    {
      for i in 0..<min(samples, count) {
        let n =
          count >= samples
          ? UInt64(i)
          : UInt64(samples) / UInt64(count) * UInt64(i) + UInt64(samples % count) * UInt64(i)
            / UInt64(count)
        requested.insert(n)
      }
    } else if value.hasSuffix("s"), let seconds = Double(value.dropLast()), seconds > 0,
      seconds * Double(sampleRate) < Double(Int.max)
    {
      let step = max(1, sampleRate / 2, Int(seconds * Double(sampleRate)))
      guard samples == 0 || (samples - 1) / step < 0xffffff / 18 else {
        throw FLACError.invalid("seek table size")
      }
      for i in stride(from: 0, to: samples, by: step) { requested.insert(UInt64(i)) }
    } else if let n = UInt64(value) {
      if samples == 0 || n < UInt64(samples) { requested.insert(n) }
    } else {
      throw FLACError.invalid("seekpoint " + value)
    }
  }
  guard requested.count + placeholders <= 0xffffff / 18 else {
    throw FLACError.invalid("seek table size")
  }
  return (requested.sorted() + Array(repeating: UInt64.max, count: placeholders)).map {
    SeekPoint(sample: $0, offset: 0, samples: 0)
  }
}

public func populateSeekTable(_ requests: [UInt64], bytes: [UInt8]) throws -> [SeekPoint] {
  let targets = Array(Set(requests.filter { $0 != .max })).sorted()
  var index = 0
  var sample: UInt64 = 0
  var offset: UInt64 = 0
  var points: [SeekPoint] = []
  let decoder = FLACDecoder { frame in
    let end = sample + UInt64(frame.sampleCount)
    if targets.indices.contains(index) && targets[index] < end {
      points.append(SeekPoint(sample: sample, offset: offset, samples: UInt16(frame.sampleCount)))
      while targets.indices.contains(index) && targets[index] < end { index += 1 }
    }
    sample = end
    offset += UInt64(frame.encodedByteCount)
  }
  try decoder.feed(bytes)
  try decoder.finish()
  let placeholders = targets.count - points.count + requests.filter({ $0 == .max }).count
  return points
    + Array(repeating: SeekPoint(sample: .max, offset: 0, samples: 0), count: placeholders)
}
