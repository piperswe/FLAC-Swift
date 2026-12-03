import FLAC
import Foundation

// Generate a stereo ramp, encode it, and recover the samples from a sequential source.
let format = try PCMFormat(sampleRate: 48_000, channels: 2, bitsPerSample: 24)
let left = (0..<9600).map { Int32($0 * 10) }
let right = left.map { -$0 }
var encoded: [UInt8] = []
let encoder = try FLACEncoder(
  format: format, write: { encoded += $0 },
  rewriteHeader: { header in
    encoded.replaceSubrange(0..<header.count, with: header)
  })
try encoder.feed(planar: [left, right])
try encoder.finish()

var frames: [Int32] = []
let decoder = FLACDecoder { frames += $0.samples }
for start in stride(from: 0, to: encoded.count, by: 512) {
  try decoder.feed(Array(encoded[start..<min(start + 512, encoded.count)]))
}
try decoder.finish()
guard frames == zip(left, right).flatMap({ [$0, $1] }) else {
  throw FLACError.invalid("PCM differs")
}
print("Decoded \(frames.count / format.channels) stereo samples.")
