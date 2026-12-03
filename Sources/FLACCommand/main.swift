import FLAC
import FLACToolSupport
import Foundation

enum CommandError: Error, CustomStringConvertible {
  case reported
  case compression(Double)
  var description: String {
    switch self {
    case .reported: return ""
    case .compression(let ratio):
      return String(format: "FAILURE: Compression failed (ratio %.3f, should be < 1.0).", ratio)
        + "\nThis happens for some files for one or more of the following reasons:"
        + "\n * Recompressing an existing FLAC from a higher to a lower compression setting."
        + "\n * Insufficient input data  (e.g. very short files, < 10000 frames)."
        + "\n * The audio data is not compressible (e.g. a full range white noise signal)."
    }
  }
}

// Each logical stream in a multi-input Ogg encode receives the next serial number.
private final class OggSerialNumbers {
  var next = UInt32.random(in: 0...UInt32(Int32.max))

  func take() -> UInt32 {
    defer { next &+= 1 }
    return next
  }
}

struct Command {
  enum Mode { case encode, decode, test, analyze }
  var mode = Mode.encode
  var replayGain = false, deleteInput = false, preserveTime = true, cueSeekpoints = true
  var pictures: [Picture] = []
  let ditherRandom = DitherRandom()
  var gainSpec: GainSpecification?
  var lax = false
  var warningsAsErrors = false, errorOnCompressionFail = false
  var verbosity = Verbosity.normal
  var quietErrors: Bool { verbosity == .quiet }
  var inputName = ""
  var inputFile: InputFile?
  var followLinks = false, ignoreChunkSizes = false
  var waveExtensible: Bool?
  var residualText = false, residualPlot = false, makeMD5 = true
  var decodeSerial: UInt32?
  var raw = false, force = false, stdout = false, ogg = false, verify = false
  var channels: Int?, depth: Int?, rate: Int?, little: Bool?, signed: Bool?
  var level = 5, blockSize: Int?, threads = 1, lpc: Int?, partitions: Int?, precision: Int?
  var exhaustive = false, midSide: Bool?, loose = false
  private let serialNumbers = OggSerialNumbers()
  var padding = 8192, skipText: String?,
    until: String?, output: String?,
    kind: String?
  var tags: [String] = [], inputs: [String] = []
  var seektable = true, channelMap = true, keepForeign = false, precisionSearch = false
  var explicitPadding = false, limitMinimumBitrate = false
  var relaxedForeign = false
  var outputPrefix: String?, cueFile: String?, cueRange: String?
  var seekSpecifications: [String] = []
  var inputSize: Int?, minimumPartition: Int?, apodization: String?
  var allowVerbatim = true, allowConstant = true, allowFixed = true, recover = false
  static let syntax = CommandOptions(
    flags: [
      "--help", "--version", "--decode", "--analyze", "--test", "--stdout", "--silent",
      "--totally-silent", "--warnings-as-errors", "--force", "--delete-input-file",
      "--preserve-modtime", "--keep-foreign-metadata", "--keep-foreign-metadata-if-present",
      "--decode-through-errors", "--no-cued-seekpoints", "--compression-level-0",
      "--compression-level-1", "--compression-level-2", "--compression-level-3",
      "--compression-level-4", "--compression-level-5", "--compression-level-6",
      "--compression-level-7", "--compression-level-8", "--compression-level-9", "--best", "--fast",
      "--verify", "--force-raw-format", "--force-aiff-format", "--force-rf64-format",
      "--force-wave64-format", "--force-legacy-wave-format", "--force-extensible-wave-format",
      "--force-aiff-c-none-format", "--force-aiff-c-sowt-format", "--lax", "--replay-gain",
      "--ignore-chunk-sizes", "--ogg", "--decode-chained-stream", "--exhaustive-model-search",
      "--mid-side", "--adaptive-mid-side", "--qlp-coeff-precision-search",
      "--error-on-compression-fail", "--limit-min-bitrate", "--residual-gnuplot", "--residual-text",
      "--no-preserve-modtime", "--no-decode-through-errors", "--no-silent", "--no-force",
      "--no-seektable", "--no-delete-input-file", "--no-keep-foreign-metadata", "--no-replay-gain",
      "--no-ignore-chunk-sizes", "--no-utf8-convert", "--no-lax", "--no-ogg",
      "--no-exhaustive-model-search", "--no-mid-side", "--no-adaptive-mid-side",
      "--no-qlp-coeff-prec-search", "--no-padding", "--no-verify", "--no-warnings-as-errors",
      "--no-residual-gnuplot", "--no-residual-text", "--no-error-on-compression-fail",
      "--disable-constant-subframes", "--disable-fixed-subframes", "--disable-verbatim-subframes",
      "--no-md5-sum",
    ],
    required: [
      "--output-prefix", "--output-name", "--skip", "--until", "--channel-map", "--cue",
      "--cuesheet", "--picture", "--tag", "--tag-from-file", "--seekpoint", "--padding",
      "--serial-number", "--blocksize", "--max-lpc-order", "--apodization", "--qlp-coeff-precision",
      "--rice-partition-order", "--threads", "--endian", "--channels", "--bps", "--sample-rate",
      "--sign", "--input-size",
    ],
    optional: [
      "--apply-replaygain-which-is-not-lossless"
    ],
    shortNames: [
      "h": "--help", "v": "--version", "d": "--decode", "a": "--analyze", "t": "--test",
      "c": "--stdout", "s": "--silent", "w": "--warnings-as-errors", "f": "--force",
      "o": "--output-name", "F": "--decode-through-errors", "T": "--tag", "0": "--fast",
      "1": "--compression-level-1", "2": "--compression-level-2", "3": "--compression-level-3",
      "4": "--compression-level-4", "5": "--compression-level-5", "6": "--compression-level-6",
      "7": "--compression-level-7", "8": "--best", "9": "--compression-level-9", "V": "--verify",
      "S": "--seekpoint", "P": "--padding", "b": "--blocksize", "e": "--exhaustive-model-search",
      "l": "--max-lpc-order", "A": "--apodization", "m": "--mid-side", "M": "--adaptive-mid-side",
      "p": "--qlp-coeff-precision-search", "q": "--qlp-coeff-precision",
      "r": "--rice-partition-order", "j": "--threads",
    ])
  init(_ arguments: [String]) throws {
    let parsed = try Self.syntax.parse(arguments)
    inputs = parsed.files
    do {
      try apply(parsed.options)
    } catch {
      if !quietErrors {
        FileHandle.standardError.write(Data("flac: \(error)\n".utf8))
        print("Type \"flac\" for a usage summary or \"flac --help\" for all options")
      }
      exit(1)
    }
  }

  private mutating func apply(_ options: [CommandOption]) throws {
    var showVersion = false
    var showHelp = false
    var testing = false
    var analyzing = false
    for option in options {
      let name = option.name
      let value = option.value
      func number() throws -> Int {
        guard let n = Int(try value()), n >= 0 else { throw FLACError.invalid(name) }
        return n
      }
      switch name {
      case "--version":
        showVersion = true
      case "--help":
        showHelp = true
      case "--no-adaptive-mid-side", "--no-mid-side":
        midSide = false
        loose = false
      case "--no-force": force = false
      case "--no-exhaustive-model-search": exhaustive = false
      case "--no-verify": verify = false
      case "--no-ogg": ogg = false
      case "--no-decode-through-errors": recover = false
      case "--no-qlp-coeff-prec-search": precisionSearch = false
      case "--no-keep-foreign-metadata":
        keepForeign = false
        relaxedForeign = false
      case "--delete-input-file": deleteInput = true
      case "--no-delete-input-file": deleteInput = false
      case "--preserve-modtime": preserveTime = true
      case "--no-preserve-modtime": preserveTime = false
      case "--no-cued-seekpoints": cueSeekpoints = false
      case "--replay-gain": replayGain = true
      case "--no-replay-gain": replayGain = false
      case "--picture": pictures.append(try readPicture(value()))
      case "--tag-from-file":
        tags.append(try vorbisTag(value(), fromFile: true))
      case "--analyze": analyzing = true
      case "--force-legacy-wave-format":
        waveExtensible = false
        kind = "wav"
      case "--force-extensible-wave-format":
        waveExtensible = true
        kind = "wav"
      case "--decode-chained-stream": followLinks = true
      case "--ignore-chunk-sizes": ignoreChunkSizes = true
      case "--no-ignore-chunk-sizes": ignoreChunkSizes = false
      case "--residual-gnuplot": residualPlot = true
      case "--no-residual-gnuplot": residualPlot = false
      case "--no-md5-sum": makeMD5 = false
      case "--residual-text": residualText = true
      case "--no-residual-text": residualText = false
      case "--decode": mode = .decode
      case "--test": testing = true
      case "--force": force = true
      case "--stdout": stdout = true
      case "--apply-replaygain-which-is-not-lossless":
        gainSpec = try GainSpecification(option.argument)
      case "--warnings-as-errors": warningsAsErrors = true
      case "--no-warnings-as-errors": warningsAsErrors = false
      case "--totally-silent": verbosity = .quiet
      case "--no-silent": verbosity = .normal
      case "--lax": lax = true
      case "--no-lax": lax = false
      case "--error-on-compression-fail": errorOnCompressionFail = true
      case "--no-error-on-compression-fail": errorOnCompressionFail = false
      case "--silent": verbosity = .errors
      case "--no-utf8-convert": break
      case "--decode-through-errors": recover = true
      case "--limit-min-bitrate": limitMinimumBitrate = true
      case "--input-size": inputSize = try number()
      case "--channel-map":
        guard try value() == "none" else { throw FLACError.invalid(name) }
        channelMap = false
      case "--keep-foreign-metadata": keepForeign = true
      case "--keep-foreign-metadata-if-present":
        keepForeign = true
        relaxedForeign = true
      case "--qlp-coeff-precision-search": precisionSearch = true
      case "--disable-verbatim-subframes": allowVerbatim = false
      case "--disable-constant-subframes": allowConstant = false
      case "--disable-fixed-subframes": allowFixed = false
      case "--apodization": apodization = (apodization.map { $0 + ";" } ?? "") + (try value())
      case "--seekpoint":
        let v = try value()
        if v == "-" {
          seekSpecifications.removeAll()
          seektable = false
        } else {
          seekSpecifications.append(v)
          seektable = true
        }
      case "--cuesheet": cueFile = try value()
      case "--cue": cueRange = try value()
      case "--force-raw-format": raw = true
      case "--force-aiff-c-sowt-format": kind = "sowt"
      case "--force-aiff-format": kind = "aiff"
      case "--force-aiff-c-none-format": kind = "aifc"
      case "--force-rf64-format": kind = "rf64"
      case "--force-wave64-format": kind = "w64"
      case "--ogg": ogg = true
      case "--verify": verify = true
      case "--exhaustive-model-search": exhaustive = true
      case "--mid-side":
        midSide = true
        loose = false
      case "--adaptive-mid-side":
        midSide = true
        loose = true
      case "--no-seektable":
        seektable = false
        seekSpecifications.removeAll()
      case "--no-padding": padding = -1
      case "--padding":
        let arg = try value()
        guard let amount = arg == "-" ? 0 : Int(arg), amount >= 0 else {
          throw FLACError.invalid("padding")
        }
        padding = amount == 0 ? -1 : amount
        explicitPadding = true
      case "--fast": level = 0
      case "--best": level = 8
      case "--compression-level-0", "--compression-level-1", "--compression-level-2",
        "--compression-level-3",
        "--compression-level-4", "--compression-level-5", "--compression-level-6",
        "--compression-level-7", "--compression-level-8":
        level = Int(name.suffix(1))!
      case "--channels": channels = try number()
      case "--bps": depth = try number()
      case "--sample-rate": rate = try number()
      case "--blocksize":
        let size = try number()
        guard (16...65535).contains(size) else { throw FLACError.invalid("block size") }
        blockSize = size
      case "--threads": threads = try number()
      case "--max-lpc-order": lpc = try number()
      case "--rice-partition-order":
        let range = try value().components(separatedBy: ",")
        guard let upper = range.last.flatMap(Int.init), range.count <= 2 else {
          throw FLACError.invalid(name)
        }
        partitions = upper
        minimumPartition = range.count == 2 ? Int(range[0]) : 0
      case "--qlp-coeff-precision": precision = try number()
      case "--serial-number":
        let serial = UInt32(truncatingIfNeeded: atol(try value()))
        serialNumbers.next = serial
        decodeSerial = serial
      case "--sign":
        let v = try value()
        guard ["signed", "unsigned"].contains(v) else { throw FLACError.invalid(name) }
        signed = v == "signed"
      case "--endian":
        let v = try value()
        guard ["little", "big"].contains(v) else { throw FLACError.invalid(name) }
        little = v == "little"
      case "--skip": skipText = try value()
      case "--until": until = try value()
      case "--output-prefix": outputPrefix = try value()
      case "--output-name": output = try value()
      case "--tag": tags.append(try vorbisTag(value()))
      case "--compression-level-9": throw FLACError.invalid("compression level '9' is reserved")
      default: throw FLACError.unsupported(name)
      }
    }
    if showVersion {
      print("flac 1.5.0")
      exit(0)
    }
    if showHelp {
      print(commandHelp)
      exit(0)
    }
    if inputs.isEmpty {
      if !quietErrors { print(commandShortHelp) }
      exit(0)
    }
    if testing { mode = .test }
    if analyzing { mode = .analyze }
    if testing && (analyzing || skipText != nil || until != nil || cueRange != nil) {
      throw FLACError.invalid("incompatible test mode options")
    }
    if cueRange != nil && (mode == .encode || skipText != nil || until != nil) {
      throw FLACError.invalid("incompatible cue range options")
    }
    let forcedFormats = options.map(\.name).filter {
      $0.hasPrefix("--force-") && $0.hasSuffix("-format")
    }
    if Set(forcedFormats).count > 1 {
      throw FLACError.invalid("conflicting force format options")
    }
    if mode != .encode
      && ((!raw && (signed != nil || little != nil)) || channels != nil || depth != nil
        || rate != nil)
    {
      throw FLACError.invalid("incompatible PCM format options for decoding")
    }
    if ignoreChunkSizes && (mode != .encode || until != nil || cueFile != nil || keepForeign) {
      throw FLACError.invalid("incompatible options for ignoring chunk sizes")
    }
    if keepForeign && (testing || analyzing) {
      throw FLACError.invalid("foreign metadata requires file output")
    }
    if output != nil && outputPrefix != nil {
      throw FLACError.invalid("output prefix and output name conflict")
    }
    if mode == .encode && cueFile != nil && inputs.count > 1 {
      throw FLACError.invalid("cuesheet requires one input")
    }
    if let depth, ![8, 16, 24, 32].contains(depth) { throw FLACError.invalid("raw PCM bit depth") }
    if let channels, !(1...8).contains(channels) {
      throw FLACError.invalid("raw PCM channel count")
    }
    if followLinks
      && (mode == .encode || skipText != nil || until != nil || cueRange != nil || recover)
    {
      throw FLACError.invalid("incompatible chained-stream options")
    }
    if replayGain
      && (mode != .encode || stdout || output == "-" || ogg
        || (inputs.contains("-") && output == nil))
    {
      throw FLACError.invalid("ReplayGain requires native FLAC file output")
    }
    guard inputs.count == 1 || output == nil else {
      throw FLACError.invalid("one output name for multiple files")
    }
  }

  func encoderOptions(for format: PCMFormat) throws -> EncoderOptions {
    var options = try EncoderOptions(level: level)
    options.threads = threads
    options.maximumLPCOrder = lpc ?? options.maximumLPCOrder
    options.blockSize = blockSize ?? (options.maximumLPCOrder == 0 ? 1152 : 4096)
    options.maximumPartitionOrder = partitions ?? options.maximumPartitionOrder
    options.coefficientPrecision = precision ?? options.coefficientPrecision
    options.allowVerbatim = allowVerbatim
    options.allowConstant = allowConstant
    options.allowFixed = allowFixed
    options.searchCoefficientPrecision = precisionSearch
    options.minimumPartitionOrder = minimumPartition ?? 0
    if let spec = apodization { options.setApodization(spec) }
    options.limitMinimumBitrate = limitMinimumBitrate
    options.verify = verify
    options.computeMD5 = makeMD5
    options.exhaustiveModelSearch = exhaustive
    if let midSide {
      options.midSide = midSide
      options.looseMidSide = loose
    }
    guard lax || options.isStreamableSubset(format: format) else {
      throw FLACError.invalid("settings exceed the FLAC Streamable Subset (use --lax)")
    }
    return options
  }

  func outputSamples(_ frame: PCMFrame, synthesis: GainSynthesis?) -> [Int32] {
    if let synthesis { return synthesis.apply(frame.samples) }
    let shift = (8 - frame.format.bitsPerSample % 8) % 8
    if mode == .decode && gainSpec != nil && shift != 0 { return frame.samples.map { $0 << shift } }
    return frame.samples
  }
  func synthesizer(_ header: FLACMetadata) throws -> GainSynthesis? {
    guard let gainSpec, header.blocks.contains(where: { $0.type == 4 }) else { return nil }
    let gain = GainSynthesis(spec: gainSpec, metadata: header, random: ditherRandom)
    if gain == nil {
      if warningsAsErrors { throw FLACError.invalid("ReplayGain tags or bit depth") }
      if !quietErrors {
        FileHandle.standardError.write(
          Data("flac: WARNING: unable to apply ReplayGain to this stream\n".utf8))
      }
    }
    return gain
  }
  private func containerHeaderSize(_ magic: String) -> Int {
    switch magic {
    case "RIFF": return 44
    case "riff": return 104
    case "RF64": return 80
    case "FORM": return 54
    default: return 0
    }
  }

  private func readForeign<T>(file: String, _ read: () throws -> T) throws -> T? {
    do { return try read() } catch {
      guard relaxedForeign && !warningsAsErrors else { throw error }
      if !quietErrors {
        FileHandle.standardError.write(
          Data("\(file): WARNING reading foreign metadata: \(error)\n".utf8))
      }
      return nil
    }
  }

  func nextEncodingContainer() -> FLACContainer {
    ogg ? .ogg(serialNumber: serialNumbers.take()) : .native
  }

  func run(_ file: String) throws -> String? {
    if keepForeign && (file == "-" || stdout || output == "-") {
      throw FLACError.invalid("foreign metadata requires seekable input and output files")
    }
    if mode == .encode && file != "-" && inputSize != nil,
      (try? URL(fileURLWithPath: file).resourceValues(forKeys: [.isRegularFileKey]).isRegularFile)
        == true
    {
      throw FLACError.invalid("input-size requires a sequential raw input")
    }
    if mode == .analyze { return try analyze(file) }
    if mode == .encode, raw || file == "-", let channels, let depth, let rate, let little,
      let signed,
      skipText == nil, until == nil, cueFile == nil, !keepForeign
    {
      let format = try PCMFormat(sampleRate: rate, channels: channels, bitsPerSample: depth)
      let handle =
        file == "-"
        ? FileHandle.standardInput : try FileHandle(forReadingFrom: URL(fileURLWithPath: file))
      defer { if file != "-" { try? handle.close() } }
      var size = inputSize
      if file != "-", let length = try? handle.seekToEnd() {
        guard let length = Int(exactly: length) else { throw FLACError.invalid("input size") }
        size = length
        try handle.seek(toOffset: 0)
      }
      let base = (file as NSString).deletingPathExtension
      let stem = outputPrefix.map { $0 + (base as NSString).lastPathComponent } ?? base
      let destination =
        stdout ? "-" : output ?? (file == "-" ? "-" : stem + (ogg ? ".oga" : ".flac"))
      try encodeStream(
        input: handle, byteCount: size, format: format, little: little, signed: signed,
        destination: destination)
      return destination
    }
    if mode == .encode, file != "-", !raw, inputSize == nil,
      skipText == nil, until == nil, cueFile == nil, !keepForeign
    {
      let url = URL(fileURLWithPath: file)
      // File-backed input lets the parser skip arbitrarily large audio chunks.
      let data = try Data(contentsOf: url, options: .mappedIfSafe)
      if ["RIFF", "RF64", "riff", "FORM"].contains(String(decoding: data.prefix(4), as: UTF8.self))
      {
        let region = try pcmRegion(data, ignoreChunkSizes: ignoreChunkSizes)
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        try input.seek(toOffset: UInt64(region.range.lowerBound))
        let base =
          outputPrefix.map { $0 + url.deletingPathExtension().lastPathComponent }
          ?? url.deletingPathExtension().path
        let destination = stdout ? "-" : output ?? base + (ogg ? ".oga" : ".flac")
        try encodeStream(
          input: input, byteCount: region.range.count, format: region.format, little: region.little,
          signed: region.signed, destination: destination,
          containerHeaderSize: containerHeaderSize(String(decoding: data.prefix(4), as: UTF8.self)),
          channelMask: region.channelMask)
        return destination
      }
    }
    if mode == .decode, inputSize == nil, !keepForeign, skipText == nil, until == nil,
      cueRange == nil
    {
      let ext = output.map { ($0 as NSString).pathExtension.lowercased() } ?? ""
      let container = kind ?? (["aiff", "aif", "aifc", "w64", "rf64"].contains(ext) ? ext : "wav")
      let suffix = raw ? "raw" : (container == "sowt" ? "aifc" : container)
      let base = (file as NSString).deletingPathExtension
      let stem = outputPrefix.map { $0 + (base as NSString).lastPathComponent } ?? base
      let destination = stdout ? "-" : output ?? (file == "-" ? "-" : stem + "." + suffix)
      try decodeStream(file: file, destination: destination, kind: container)
      return destination
    }
    if mode == .test && inputSize == nil {
      let input = file == "-" ? FileHandle.standardInput : try FileHandle(forReadingFrom: URL(fileURLWithPath: file))
      defer { if file != "-" { try? input.close() } }
      if file != "-" { try inspectTestTags(input) }
      let decoder = CommandDecoder(self) { _ in }
      while let bytes = try input.read(upToCount: 65536), !bytes.isEmpty {
        try decoder.feed(Array(bytes))
      }
      try decoder.finish()
      return nil
    }
    let bytes: [UInt8]
    if let inputSize {
      let handle =
        file == "-"
        ? FileHandle.standardInput : try FileHandle(forReadingFrom: URL(fileURLWithPath: file))
      defer { if file != "-" { try? handle.close() } }
      var data = Data()
      while data.count < inputSize {
        guard let more = try handle.read(upToCount: min(65536, inputSize - data.count)),
          !more.isEmpty
        else { throw FLACError.truncated }
        data.append(more)
      }
      bytes = Array(data)
    } else {
      bytes = try readBytes(file)
    }
    let suffix = (file as NSString).pathExtension.lowercased()
    let inputFLAC =
      (mode != .encode || !raw)
      && (bytes.starts(with: "fLaC".utf8) || bytes.starts(with: "OggS".utf8))
    var gainFrames: [(Range<Int>, GainSynthesis)] = []
    var audio: PCMAudio
    var sourceBlocks: [MetadataBlock] = []
    if mode != .encode || inputFLAC {
      var initial: PCMFormat?
      var synthesis: GainSynthesis?
      var samples: [Int32] = []
      let decoder = CommandDecoder(
        self,
        onMetadata: { header in
          if mode == .decode { synthesis = try synthesizer(header) }
          if initial == nil {
            initial = header.streamInfo.format
            sourceBlocks = header.blocks
          }
        }
      ) { frame in
        if mode != .test {
          guard initial == frame.format else {
            throw FLACError.unsupported("changing PCM output format")
          }
          if let synthesis, skipText != nil || until != nil || cueRange != nil {
            // The dither sequence starts at the first selected sample, in channel order per frame.
            gainFrames.append((samples.count..<(samples.count + frame.samples.count), synthesis))
            samples += frame.samples
          } else {
            samples += outputSamples(frame, synthesis: synthesis)
          }
        }
      }
      try decoder.feed(bytes)
      try decoder.finish()
      if mode == .test { return nil }
      guard let initial else { throw FLACError.invalid("missing format") }
      audio = PCMAudio(
        format: initial, samples: samples, storageAligned: gainSpec != nil && mode == .decode)
    } else if raw || suffix == "raw" {
      guard let channels, let depth, let rate, let little, let signed else {
        throw FLACError.invalid("raw PCM requires channels, bps, sample-rate, endian and sign")
      }
      audio = try readRaw(
        bytes, format: PCMFormat(sampleRate: rate, channels: channels, bitsPerSample: depth),
        little: little, signed: signed)
    } else {
      audio = try readPCMFile(bytes, ignoreChunkSizes: ignoreChunkSizes)
    }
    func samplePosition(_ text: String) throws -> Int {
      let parts = text.split(separator: ":", omittingEmptySubsequences: false)
      if parts.count == 1, let n = Int(text) { return n }
      guard parts.count == 2, let minutes = Int(parts[0]), let seconds = Double(parts[1]),
        seconds >= 0, seconds < 60
      else { throw FLACError.invalid("time specification " + text) }
      let samples = (Double(minutes.magnitude) * 60 + seconds) * Double(audio.format.sampleRate)
      guard samples.isFinite, samples < Double(Int.max) else {
        throw FLACError.invalid("time out of range")
      }
      return text.hasPrefix("-") ? -Int(samples) : Int(samples)
    }
    var skip = try skipText.map(samplePosition) ?? 0
    let length = audio.samples.count / audio.format.channels
    guard skip >= 0 && skip <= length else { throw FLACError.invalid("skip") }
    var end = length
    if let until {
      let n = try samplePosition(until)
      if until.hasPrefix("+") {
        guard n <= length - skip else { throw FLACError.invalid("until") }
        end = skip + n
      } else if until.hasPrefix("-") {
        end = length + n
      } else if n != 0 {
        end = n
      }
    }
    if let cueRange {
      guard skipText == nil && until == nil,
        case .cueSheet(let cue) = sourceBlocks.first(where: { $0.type == 5 })
      else { throw FLACError.invalid("cue range") }
      let range = cueRange.components(separatedBy: "-")
      guard range.count <= 2 else { throw FLACError.invalid(cueRange) }
      let points: [(Int, UInt64)] = cue.tracks.flatMap { track in
        track.indices.map { (Int(track.number) * 256 + Int($0.number), track.offset &+ $0.offset) }
      }
      func offset(_ spec: String, lower: Bool) throws -> Int {
        if spec.isEmpty { return lower ? 0 : length }
        let parts = spec.components(separatedBy: ".")
        guard parts.count == 2, let track = UInt8(parts[0]), let index = UInt8(parts[1]) else {
          throw FLACError.invalid(cueRange)
        }
        let key = Int(track) * 256 + Int(index)
        let n =
          lower
          ? points.last(where: { $0.0 <= key })?.1 ?? 0
          : points.first(where: { $0.0 >= key })?.1 ?? UInt64(length)
        guard n <= UInt64(length) else { throw FLACError.invalid("cue offset") }
        return Int(n)
      }
      skip = try offset(range[0], lower: true)
      if range.count == 2 { end = try offset(range[1], lower: false) }
    }
    guard skip <= end, end <= length else { throw FLACError.invalid("sample range") }
    if skip != 0 || end != length || !gainFrames.isEmpty {
      let channels = audio.format.channels
      let selected = (skip * channels)..<(end * channels)
      var samples = Array(audio.samples[selected])
      for (frame, synthesis) in gainFrames {
        let segment = frame.clamped(to: selected)
        guard !segment.isEmpty else { continue }
        let start = segment.lowerBound - selected.lowerBound
        samples.replaceSubrange(
          start..<(start + segment.count), with: synthesis.apply(Array(audio.samples[segment])))
      }
      audio = PCMAudio(format: audio.format, samples: samples, storageAligned: audio.storageAligned, channelMask: audio.channelMask)
    }
    let foreign: (kind: String, bytes: [UInt8])?
    if keepForeign && mode == .decode {
      foreign = try readForeign(file: file) {
        try restoreForeignMetadata(sourceBlocks, audio: audio)
      }
    } else {
      foreign = nil
    }
    let destinationSuffix = output.map { ($0 as NSString).pathExtension.lowercased() } ?? ""
    let pcmKind =
      kind
      ?? (["aiff", "aif", "aifc", "w64", "rf64"].contains(destinationSuffix)
        ? destinationSuffix : "wav")
    let ext =
      mode == .encode
      ? (ogg ? "oga" : "flac")
      : (raw ? "raw" : foreign?.kind ?? (pcmKind == "sowt" ? "aifc" : pcmKind))
    let destination =
      stdout
      ? "-"
      : output
        ?? (file == "-"
          ? "-"
          : (outputPrefix.map {
            $0 + ((file as NSString).lastPathComponent as NSString).deletingPathExtension
          } ?? (file as NSString).deletingPathExtension) + "." + ext)
    let result: [UInt8]
    if mode == .encode {
      var blocks: [MetadataBlock] = []
      let sampleCount = audio.samples.count / audio.format.channels
      let cue: CueSheet?
      if let cueFile {
        let f = audio.format
        cue = try readCueSheet(
          String(decoding: readBytes(cueFile), as: UTF8.self), sampleRate: f.sampleRate,
          cd: f.sampleRate == 44100 && f.bitsPerSample == 16 && f.channels <= 2,
          leadOut: UInt64(sampleCount))
      } else {
        cue = nil
      }
      if seektable && !ogg && sampleCount > 0 {
        var specs = seekSpecifications.isEmpty ? ["10s"] : seekSpecifications
        if cueSeekpoints, let cue {
          specs += cue.tracks.dropLast().flatMap { t in
            t.indices.filter { $0.number == 1 }.map { String(t.offset + $0.offset) }
          }
        }
        let points = try outputSeekPoints(
          specs, samples: sampleCount, rate: audio.format.sampleRate, destination: destination)
        if !points.isEmpty { blocks.append(.seekTable(points)) }
      }
      if let cue { blocks.append(.cueSheet(cue)) }
      let encodingFields = try encodingTags(
        mask: inputFLAC ? channelMask(in: sourceBlocks) : audio.channelMask,
        channels: audio.format.channels, fromContainer: !inputFLAC)
      blocks.append(.comments(vendor: "", fields: encodingFields))
      if keepForeign {
        guard
          !raw && !inputFLAC
            && ["RIFF", "RF64", "riff", "FORM"].contains(
              String(decoding: bytes.prefix(4), as: UTF8.self))
        else {
          throw FLACError.invalid("foreign metadata requires a PCM container")
        }
        blocks += try readForeign(file: file) { try foreignMetadata(bytes) } ?? []
      }
      if let size = paddingSize(samples: sampleCount, rate: audio.format.sampleRate) {
        blocks.append(.padding(size))
      }
      if inputFLAC {
        let preserveTime = skip == 0 && end == length
        var retained = sourceBlocks.filter { block in
          switch block {
          case .padding: return false
          case .comments: return tags.isEmpty
          case .cueSheet(let old):
            return cue == nil && old.tracks.last?.offset == UInt64(sampleCount)
          case .seekTable: return seektable && seekSpecifications.isEmpty && preserveTime
          default: return true
          }
        }
        if !tags.isEmpty || !retained.contains(where: { $0.type == 4 }) {
          if !tags.isEmpty, sourceBlocks.contains(where: { $0.type == 4 }) {
            if !quietErrors { message("\(inputName): WARNING, replacing tags from input FLAC file with those given on the command-line\n") }
            if warningsAsErrors { throw CommandError.reported }
          }
          retained.insert(.comments(vendor: "", fields: encodingFields), at: 0)
        }
        if let cue { retained.insert(.cueSheet(cue), at: 0) }
        if let seek = blocks.first(where: { $0.type == 3 }),
          !retained.contains(where: { $0.type == 3 })
        {
          retained.insert(seek, at: 0)
        }
        if padding >= 0 {
          let sizes = sourceBlocks.compactMap { b -> Int? in
            if case .padding(let n) = b { return n }
            return nil
          }
          let existing = sizes.isEmpty ? nil : sizes.reduce(0, +)
          if let size = paddingSize(samples: sampleCount, rate: audio.format.sampleRate, existing: existing) {
            retained.append(.padding(size))
          }
        }
        blocks = retained
      }
      if !pictures.isEmpty {
        blocks.insert(
          contentsOf: pictures.map(MetadataBlock.picture),
          at: blocks.firstIndex(where: { $0.type == 1 }) ?? blocks.count)
      }
      let magic = String(decoding: bytes.prefix(4), as: UTF8.self)
      let unknownRaw = (raw || suffix == "raw") && file == "-" && inputSize == nil
      let sampleEstimate = unknownRaw ? 0 : sampleCount
      let inputEstimate: UInt64
      if inputFLAC {
        // FLAC inputs are compared to their compressed size, scaled to the selected samples.
        if file == "-" || length == 0 {
          inputEstimate = 0
        } else {
          let product = UInt64(bytes.count).multipliedFullWidth(by: UInt64(sampleCount))
          inputEstimate = UInt64(length).dividingFullWidth(product).quotient
        }
      } else {
        let overhead = raw || suffix == "raw" ? 0 : containerHeaderSize(magic)
        inputEstimate =
          UInt64(sampleEstimate)
          * UInt64(audio.format.channels * ((audio.format.bitsPerSample + 7) / 8))
          + UInt64(overhead)
      }
      try encodeOutput(
        format: audio.format, metadata: blocks, sampleEstimate: sampleEstimate,
        inputEstimate: inputEstimate, destination: destination
      ) { try $0.feed(interleaved: audio.samples) }
      return destination
    } else if let foreign {
      result = foreign.bytes
    } else if raw {
      guard let little, let signed else {
        throw FLACError.invalid("raw output requires endian and sign")
      }
      guard audio.format.bitsPerSample.isMultiple(of: 8) else {
        throw FLACError.invalid("raw output requires byte-aligned samples")
      }
      result = writeRaw(audio, little: little, signed: signed)
    } else {
      result = try writePCMFile(
        audio, kind: pcmKind, channelMap: channelMap, waveExtensible: waveExtensible,
        channelMask: channelMask(in: sourceBlocks))
    }
    try withOutput(destination) { sink, _ in try sink.write(contentsOf: Data(result)) }
    return destination
  }
}
do {
  let command = try Command(Array(CommandLine.arguments.dropFirst()))
  var outputs: [(source: InputFile?, output: String)] = []
  var failed = false
  command.announce()
  for file in command.inputs {
    var current = command
    current.inputName = (file as NSString).lastPathComponent
    current.inputFile = InputFile(file)
    do {
      if let destination = try current.run(file) { outputs.append((current.inputFile, destination)) }
    } catch CommandError.reported {
      failed = true
    } catch let error as CommandError {
      failed = true
      if !command.quietErrors { command.message("\(error)\n") }
    } catch {
      failed = true
      if !command.quietErrors { FileHandle.standardError.write(Data("flac: \(error)\n".utf8)) }
    }
  }
  if command.replayGain && !failed { try writeGains(outputs.map(\.output)) }
  for pair in outputs {
    try pair.source?.finish(output: pair.output, preserve: command.preserveTime,
                            delete: command.deleteInput && command.mode != .analyze)
  }
  if failed { exit(1) }
} catch {
  FileHandle.standardError.write(Data("flac: \(error)\n".utf8))
  exit(1)
}
