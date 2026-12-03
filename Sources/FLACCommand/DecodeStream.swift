import FLAC
import FLACToolSupport
import Foundation

extension Command {
  func channelMask(in blocks: [MetadataBlock]) -> UInt32? {
    guard mode == .encode || channelMap || gainSpec != nil else { return nil }
    let key = "WAVEFORMATEXTENSIBLE_CHANNEL_MASK=0X"
    for case .comments(_, let fields) in blocks {
      if let field = fields.first(where: { $0.uppercased().hasPrefix(key) }) {
        let digits = field.dropFirst(key.count).prefix(while: { $0.isHexDigit })
        if let mask = UInt32(digits, radix: 16), mask != 0 { return mask }
      }
    }
    return nil
  }

  func decodeStream(file: String, destination: String, kind: String) throws {
    if raw && (little == nil || signed == nil) {
      throw FLACError.invalid("raw output requires endian and sign")
    }
    let input =
      file == "-"
      ? FileHandle.standardInput : try FileHandle(forReadingFrom: URL(fileURLWithPath: file))
    defer { if file != "-" { try? input.close() } }
    let aiff = ["aif", "aiff", "aifc", "sowt"].contains(kind)
    try withOutput(destination) { sink, seekable in
      var synthesis: GainSynthesis?
      var format: PCMFormat?
      var channelMask: UInt32?
      var samples: UInt64 = 0
      var declaredSamples: UInt64 = 0
      func header(_ format: PCMFormat, samples: UInt64?) throws -> Data {
        try Data(
          pcmFileHeader(
            format: format, kind: kind, samples: samples, channelMap: channelMap,
            waveExtensible: waveExtensible, channelMask: channelMask))
      }
      func start(_ next: PCMFormat, total: UInt64? = nil) throws {
        if let format {
          guard format == next else { throw FLACError.unsupported("changing PCM output format") }
          return
        }
        if raw && !next.bitsPerSample.isMultiple(of: 8) {
          throw FLACError.invalid("raw output requires byte-aligned samples")
        }
        format = next
        if !raw {
          if total == nil && !seekable {
            let name =
              [
                "w64": "Wave64", "rf64": "RF64", "aif": "AIFF", "aiff": "AIFF",
                "aifc": "AIFC", "sowt": "AIFC",
              ][kind] ?? "WAVE"
            if !quietErrors {
              message(
                "\(inputName): WARNING, don't have accurate sample count available for \(name) header.\n"
                  + "             Generated \(name) file will have a data chunk size of 0.  Try\n"
                  + "             decoding directly to a file instead.\n")
            }
            if warningsAsErrors { throw CommandError.reported }
          }
          try sink.write(contentsOf: header(next, samples: total))
        }
      }
      let decoder = CommandDecoder(
        self,
        onMetadata: { metadata in
          synthesis = try synthesizer(metadata)
          if format == nil { channelMask = self.channelMask(in: metadata.blocks) }
          let info = metadata.streamInfo
          declaredSamples = info.totalSamples
          try start(info.format, total: info.totalSamples == 0 ? nil : info.totalSamples)
        }
      ) { frame in
        try start(frame.format)
        let pcm = PCMAudio(
          format: frame.format, samples: outputSamples(frame, synthesis: synthesis),
          storageAligned: gainSpec != nil)
        let bytes = writeRaw(
          pcm, little: raw ? little == true : !aiff || kind == "sowt",
          signed: raw ? signed == true : aiff || frame.format.bitsPerSample > 8)
        samples += UInt64(frame.sampleCount)
        try sink.write(contentsOf: Data(bytes))
      }
      while let bytes = try input.read(upToCount: 65536), !bytes.isEmpty {
        try decoder.feed(Array(bytes))
      }
      try decoder.finish {
        guard !raw else { return }
        guard let format else { throw FLACError.invalid("missing audio format") }
        let alignment: UInt64 = kind == "w64" ? 8 : 2
        // The reference aligns the payload using the length declared by STREAMINFO.
        let declaredBytes =
          declaredSamples * UInt64(format.channels * ((format.bitsPerSample + 7) / 8))
        let pad = Int((alignment - declaredBytes % alignment) % alignment)
        if pad > 0 { try sink.write(contentsOf: Data(repeating: 0, count: pad)) }
        if seekable {
          try sink.seek(toOffset: 0)
          try sink.write(contentsOf: header(format, samples: samples == 0 ? nil : samples))
        }
      }
    }
  }
}
