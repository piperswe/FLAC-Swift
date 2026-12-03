import FLAC
// ReplayGain analysis, adapted from the FLAC 1.5.0 LGPL library. See COPYING.LGPL.
import Foundation

public struct ReplayGain {
  var histogram = [Int](repeating: 0, count: 12000)
  public private(set) var peak: Float = 0

  public var gain: Float {
    let windows = histogram.reduce(0, +)
    guard windows > 0 else { return -24601 }
    var upper = (windows + 19) / 20
    for i in histogram.indices.reversed() {
      upper -= histogram[i]
      if upper <= 0 { return 64.82 - Float(i) / 100 }
    }
    return -24601
  }
  public init() {}
  public mutating func combine(_ track: Self) {
    for i in histogram.indices { histogram[i] += track.histogram[i] }
    peak = max(peak, track.peak)
  }
  public init(audio: PCMAudio) throws {
    let f = audio.format
    var rate = f.sampleRate
    var step = 1
    while rate > 48000 {
      rate /= 2
      step *= 2
    }
    guard let filters = replayGainFilters[rate], f.channels <= 2 else {
      throw FLACError.unsupported("ReplayGain format")
    }
    let count = audio.samples.count / f.channels
    let window = (rate * 50 + 999) / 1000
    let scale = pow(Float(2), Float(16 - f.bitsPerSample))
    let divisor = Float(UInt64(1) << (f.bitsPerSample - 1))
    peak = Float(audio.samples.reduce(UInt32(0)) { max($0, $1.magnitude) }) / divisor
    var energies = [Double](repeating: 0, count: count / step)
    for c in 0..<f.channels {
      // Prefix each filter's history with ten zero samples for the initial state.
      var input = [Float](repeating: 0, count: 10)
      for i in 0..<energies.count {
        input.append(Float(audio.samples[i * step * f.channels + c]) * scale)
      }
      func filter(_ input: [Float], _ b: [Float], _ a: [Float]) -> [Float] {
        var output = [Float](repeating: 0, count: input.count)
        for i in 10..<input.count {
          var y = Double(input[i] * b[0])
          for k in 1..<b.count { y += Double(input[i - k] * b[k] - output[i - k] * a[k]) }
          output[i] = Float(y)
        }
        return output
      }
      let first = filter(input, filters[0], filters[1])
      let second = filter(first, filters[2], filters[3])
      for i in energies.indices { energies[i] += Double(second[i + 10] * second[i + 10]) }
    }
    for i in 0..<(energies.count / window) {
      let sum = energies[i * window..<(i + 1) * window].reduce(0, +)
      let bin = Int(1000 * log10(sum / Double(window * f.channels) + 1e-37))
      histogram[min(11999, max(0, bin))] += 1
    }
  }
  public func tags(album: Self) -> [String] {
    [
      "REPLAYGAIN_REFERENCE_LOUDNESS=89.0 dB",
      String(format: "REPLAYGAIN_TRACK_GAIN=%+.2f dB", gain),
      String(format: "REPLAYGAIN_TRACK_PEAK=%.8f", peak),
      String(format: "REPLAYGAIN_ALBUM_GAIN=%+.2f dB", album.gain),
      String(format: "REPLAYGAIN_ALBUM_PEAK=%.8f", album.peak),
    ]
  }
}
