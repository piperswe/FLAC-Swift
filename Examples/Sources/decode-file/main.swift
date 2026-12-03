// Swift port of examples/c/decode/file. See COPYING.Xiph.
import FLAC
import Foundation
import WaveExample

runFileExample(usage: "decode-file infile.flac outfile.wav") { input, url in
  try withOutput(url) { output in
    let decoder = FLACDecoder(
      followLinks: false,
      onMetadata: { metadata in
        try output.write(contentsOf: StereoWave(info: metadata.streamInfo).header)
      },
      onFrame: { frame in
        guard frame.format.bitsPerSample == 16, frame.format.channels == 2 else {
          throw FLACError.unsupported("expected 16-bit stereo frames")
        }
        let pcm = frame.samples.map { Int16($0).littleEndian }
        try pcm.withUnsafeBytes { try output.write(contentsOf: Data($0)) }
      })
    while let bytes = try input.read(upToCount: 65536), !bytes.isEmpty {
      try decoder.feed(Array(bytes))
    }
    try decoder.finish()
  }
}
