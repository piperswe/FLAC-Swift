import FLAC
import FLACToolSupport
import Foundation

extension Command {
  func decodeStream(file: String, destination: String) throws {
    if raw && (little == nil || signed == nil) {
      throw FLACError.invalid("raw output requires endian and sign")
    }
    let input = try FileHandle(forReadingFrom: URL(fileURLWithPath: file))
    defer { try? input.close() }
    try withOutput(destination) { sink, _ in
      var synthesis: GainSynthesis?
      var format: PCMFormat?
      var header: [UInt8] = []
      var size: UInt64 = 0
      func start(_ next: PCMFormat) throws {
        if let format {
          guard format == next else { throw FLACError.unsupported("changing PCM output format") }
          return
        }
        if raw && !next.bitsPerSample.isMultiple(of: 8) {
          throw FLACError.invalid("raw output requires byte-aligned samples")
        }
        format = next
        if !raw {
          header = try writePCMFile(
            PCMAudio(format: next, samples: []), kind: "wav", channelMap: channelMap,
            waveExtensible: waveExtensible)
          try sink.write(contentsOf: Data(header))
        }
      }
      let decoder = FLACDecoder(
        recoverErrors: recover, serialNumber: decodeSerial, followLinks: followLinks,
        onMetadata: {
          synthesis = try synthesizer($0)
          try start($0.streamInfo.format)
        }
      ) { frame in
        try start(frame.format)
        let pcm = PCMAudio(
          format: frame.format, samples: outputSamples(frame, synthesis: synthesis),
          storageAligned: gainSpec != nil)
        let bytes = writeRaw(
          pcm, little: raw ? little == true : true,
          signed: raw ? signed == true : frame.format.bitsPerSample > 8)
        size += UInt64(bytes.count)
        try sink.write(contentsOf: Data(bytes))
      }
      while let bytes = try input.read(upToCount: 65536), !bytes.isEmpty {
        try decoder.feed(Array(bytes))
      }
      try decoder.finish()
      if !raw {
        guard format != nil else { throw FLACError.invalid("missing audio format") }
        let pad = size & 1
        let riffSize = UInt64(header.count - 8) + size + pad
        guard riffSize <= UInt32.max else { throw FLACError.invalid("RIFF size limit") }
        if pad > 0 { try sink.write(contentsOf: Data([0])) }
        for i in 0..<4 {
          header[4 + i] = UInt8(truncatingIfNeeded: riffSize >> (8 * i))
          header[header.count - 4 + i] = UInt8(truncatingIfNeeded: size >> (8 * i))
        }
        try sink.seek(toOffset: 0)
        try sink.write(contentsOf: Data(header))
      }
    }
  }
}
