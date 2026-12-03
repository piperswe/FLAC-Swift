// Swift port of examples/c/encode/file. See COPYING.Xiph.
import FLAC
import Foundation
import WaveExample

runFileExample(usage: "encode-file infile.wav outfile.flac") { input, url in
  let wave = try StereoWave(header: input.read(upToCount: 44) ?? Data())
  var options = try EncoderOptions(level: 5)
  options.verify = true
  let metadata: [MetadataBlock] = [
    .comments(vendor: "", fields: ["ARTIST=Some Artist", "YEAR=1984"]), .padding(1234),
  ]
  try withOutput(url) { output in
    let encoder = try FLACEncoder(
      format: wave.format, options: options, metadata: metadata,
      estimatedSamples: wave.samples, write: { try output.write(contentsOf: $0) },
      rewriteHeader: { header in
        try output.seek(toOffset: 0)
        try output.write(contentsOf: header)
      })
    var remaining = wave.samples
    while remaining > 0 {
      let count = Int(min(remaining, 1024)) * 4
      var bytes = Data()
      while bytes.count < count {
        guard let part = try input.read(upToCount: count - bytes.count), !part.isEmpty else {
          throw FLACError.truncated
        }
        bytes.append(part)
      }
      let pcm = stride(from: 0, to: bytes.count, by: 2).map { i in
        Int32(Int16(bitPattern: UInt16(bytes[i]) | UInt16(bytes[i + 1]) << 8))
      }
      try encoder.feed(interleaved: pcm)
      remaining -= UInt64(count / 4)
    }
    try encoder.finish()
  }
}
