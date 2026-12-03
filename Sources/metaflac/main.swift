import FLAC
import FLACToolSupport
import Foundation

private let names = [
  "STREAMINFO", "PADDING", "APPLICATION", "SEEKTABLE", "VORBIS_COMMENT", "CUESHEET", "PICTURE",
]
private func hex(_ bytes: [UInt8]) -> String { bytes.map { String(format: "%02x", $0) }.joined() }

private func dumpBytes(_ bytes: [UInt8]) -> [String] {
  var output: [String] = []
  for start in stride(from: 0, to: bytes.count, by: 16) {
    let row = bytes[start..<min(start + 16, bytes.count)]
    let padded = row + Array(repeating: 0, count: 16 - row.count)
    let ascii = String(decoding: row.map { (32...126).contains($0) ? $0 : 46 }, as: UTF8.self)
    output.append(
      String(format: "    %08X: ", start) + padded.map { String(format: "%02X ", $0) }.joined()
        + ascii + String(repeating: " ", count: 16 - row.count))
  }
  return output
}

private func describe(_ block: MetadataBlock, index: Int, last: Bool) throws -> [String] {
  var lines = [
    "METADATA block #\(index)",
    "  type: \(block.type) (\(Int(block.type) < names.count ? names[Int(block.type)] : "UNKNOWN"))",
    "  is last: \(last)", "  length: \(try block.payload().count)",
  ]
  switch block {
  case .streamInfo(let s):
    lines += [
      "  minimum blocksize: \(s.minimumBlockSize) samples",
      "  maximum blocksize: \(s.maximumBlockSize) samples",
      "  minimum framesize: \(s.minimumFrameSize) bytes",
      "  maximum framesize: \(s.maximumFrameSize) bytes",
      "  sample_rate: \(s.format.sampleRate) Hz", "  channels: \(s.format.channels)",
      "  bits-per-sample: \(s.format.bitsPerSample)",
      "  total samples: \(s.totalSamples)", "  MD5 signature: \(hex(s.md5))",
    ]
  case .comments(let vendor, let fields):
    lines += ["  vendor string: " + vendor, "  comments: \(fields.count)"]
    lines += fields.enumerated().map { "    comment[\($0.offset)]: \($0.element)" }
  case .seekTable(let points):
    lines.append("  seek points: \(points.count)")
    lines += points.enumerated().map { i, p in
      "    point \(i): "
        + (p.sample == .max
          ? "PLACEHOLDER"
          : "sample_number=\(p.sample), stream_offset=\(p.offset), frame_samples=\(p.samples)")
    }
  case .picture(let p):
    let roles = [
      "Other",
      "32x32 pixels 'file icon' (PNG only)",
      "Other file icon",
      "Cover (front)",
      "Cover (back)",
      "Leaflet page",
      "Media (e.g. label side of CD)",
      "Lead artist/lead performer/soloist",
      "Artist/performer",
      "Conductor",
      "Band/Orchestra",
      "Composer",
      "Lyricist/text writer",
      "Recording Location",
      "During recording",
      "During performance",
      "Movie/video screen capture",
      "A bright coloured fish",
      "Illustration",
      "Band/artist logotype",
      "Publisher/Studio logotype",
    ]
    let role = p.type < roles.count ? roles[Int(p.type)] : "Unknown"
    lines += [
      "  type: \(p.type) (\(role))", "  MIME type: " + p.mimeType,
      "  description: " + p.description,
      "  width: \(p.width)", "  height: \(p.height)", "  depth: \(p.depth)",
      "  colors: \(p.colors)" + (p.colors == 0 ? " (unindexed)" : ""),
      "  data length: \(p.data.count)", "  data:",
    ]
    lines += dumpBytes(p.data)
  case .unknown(_, let data): lines += ["  data contents:"] + dumpBytes(data)
  case .application(let id, _):
    lines += [String(format: "  application ID: %08x", id), "  data contents:"]
  case .cueSheet(let sheet):
    lines += [
      "  media catalog number: " + String(decoding: sheet.catalog, as: UTF8.self),
      "  lead-in: \(sheet.leadIn)", "  is CD: \(sheet.isCD)",
      "  number of tracks: \(sheet.tracks.count)",
    ]
    for (i, t) in sheet.tracks.enumerated() {
      let last = i == sheet.tracks.count - 1
      lines += [
        "    track[\(i)]", "      offset: \(t.offset)",
        "      number: \(t.number)" + (last ? " (LEAD-OUT)" : ""),
      ]
      if !last {
        lines += [
          "      ISRC: " + String(decoding: t.isrc, as: UTF8.self),
          "      type: " + (t.isData ? "DATA" : "AUDIO"),
          "      pre-emphasis: \(t.preEmphasis)",
          "      number of index points: \(t.indices.count)",
        ]
        for (j, v) in t.indices.enumerated() {
          lines += [
            "        index[\(j)]", "          offset: \(v.offset)", "          number: \(v.number)",
          ]
        }
      }
    }
  default: break
  }
  return lines
}

private struct Command {
  var preserveStats = false, binary = false, headerless = false, dumpApplications = false
  var appendSource: String?, cueSeekpoints = true
  var operations: [(String, String?)] = []
  var files: [String] = [], output: String?, prefix: Bool?, usePadding = true
  var types: Set<String>?, excluded: Set<String>?, numbers: Set<Int>?
  static let optionsWithValue: Set<String> = [
    "--output-name",
    "--set-md5sum",
    "--set-min-blocksize",
    "--set-max-blocksize",
    "--set-min-framesize",
    "--set-max-framesize",
    "--set-sample-rate",
    "--set-channels",
    "--set-bps",
    "--set-total-samples",
    "--show-tag",
    "--remove-all-tags-except",
    "--remove-tag",
    "--remove-first-tag",
    "--set-tag",
    "--set-tag-from-file",
    "--import-tags-from",
    "--export-tags-to",
    "--import-cuesheet-from",
    "--export-cuesheet-to",
    "--import-picture-from",
    "--export-picture-to",
    "--add-seekpoint",
    "--add-padding",
    "--block-number",
    "--block-type",
    "--except-block-type",
    "--data-format",
    "--application-data-format",
    "--from-file",
  ]
  init(_ args: [String]) throws {
    var i = 0
    while i < args.count {
      let arg = args[i]
      i += 1
      if arg == "--" {
        files += args[i...]
        break
      }
      if arg == "-o" {
        guard i < args.count else { throw FLACError.invalid(arg) }
        output = args[i]
        i += 1
        continue
      }
      if !arg.hasPrefix("--") {
        files.append(arg)
        continue
      }
      let tokens = arg.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
      let name = String(tokens[0])
      var value = tokens.count == 2 ? String(tokens[1]) : nil
      if Self.optionsWithValue.contains(name) {
        if value == nil {
          guard i < args.count else { throw FLACError.invalid(name) }
          value = args[i]
          i += 1
        }
      } else if value != nil {
        throw FLACError.invalid(name)
      }
      switch name {
      case "--version":
        print("metaflac 1.5.0")
        exit(0)
      case "--help":
        print(commandHelp)
        exit(0)
      case "--with-filename": prefix = true
      case "--no-filename": prefix = false
      case "--preserve-modtime": preserveStats = true
      case "--no-utf8-convert": break
      case "--data-format":
        guard let value, ["text", "binary", "binary-headerless"].contains(value) else {
          throw FLACError.invalid(name)
        }
        binary = value != "text"
        headerless = value == "binary-headerless"
      case "--application-data-format":
        guard let value, ["hexdump", "text"].contains(value) else { throw FLACError.invalid(name) }
        dumpApplications = value == "hexdump"
      case "--from-file": appendSource = value
      case "--no-cued-seekpoints": cueSeekpoints = false
      case "--dont-use-padding": usePadding = false
      case "--output-name": output = value
      case "--block-type", "--except-block-type":
        guard let value else { throw FLACError.invalid(name) }
        let set = Set(value.components(separatedBy: ","))
        if name == "--block-type" { types = set } else { excluded = set }
      case "--block-number":
        guard let value else { throw FLACError.invalid(name) }
        numbers = Set(
          try value.components(separatedBy: ",").map {
            guard let i = Int($0), i >= 0 else { throw FLACError.invalid(name) }
            return i
          })
      default: operations.append((name, value))
      }
    }
    let major: Set<String> = [
      "--list", "--append", "--remove", "--remove-all", "--merge-padding", "--sort-padding",
    ]
    guard !operations.contains(where: { major.contains($0.0) }) || operations.count == 1,
      types == nil || excluded == nil
    else { throw FLACError.invalid("conflicting operations") }
    if files.count > 1
      && operations.contains(where: {
        ["--import-cuesheet-from", "--export-cuesheet-to", "--export-picture-to"].contains($0.0)
          || ($0.0 == "--import-tags-from" && $0.1 == "-")
      })
    {
      throw FLACError.invalid("operation requires one input file")
    }
    guard !files.isEmpty, output == nil || files.count == 1 else {
      throw FLACError.invalid("file arguments")
    }
  }
  func run(_ file: String, trackGain: ReplayGain?, albumGain: ReplayGain) throws {
    let url = URL(fileURLWithPath: file)
    var metadata = try FLACMetadata(file: url)
    let original = metadata.blocks
    let originalInfo = metadata.streamInfo
    func show(_ text: String) {
      FileHandle.standardOutput.write(
        Data(((prefix ?? (files.count > 1) ? file + ":" : "") + text + "\n").utf8))
    }
    func selected(_ block: MetadataBlock, _ i: Int) -> Bool {
      let name = Int(block.type) < names.count ? names[Int(block.type)] : "UNKNOWN"
      var matching = Set([name])
      if case .application(let id, _) = block {
        let bytes = (0..<4).reversed().map { UInt8(truncatingIfNeeded: id >> ($0 * 8)) }
        matching.insert("APPLICATION:" + String(decoding: bytes, as: UTF8.self))
        matching.insert(String(format: "APPLICATION:0x%08x", id))
      }
      return (numbers?.contains(i) ?? true) && !(types?.isDisjoint(with: matching) ?? false)
        && (excluded?.isDisjoint(with: matching) ?? true)
    }
    for (op, value) in operations {
      let s = metadata.streamInfo
      let comment = metadata.blocks.firstIndex { $0.type == 4 }
      var vendor = "reference libFLAC 1.5.0 20250211"
      var fields: [String] = []
      if let comment, case .comments(let v, let f) = metadata.blocks[comment] {
        vendor = v
        fields = f
      }
      func matches(_ field: String) -> Bool {
        field.split(separator: "=", maxSplits: 1).first.map {
          String($0).caseInsensitiveCompare(value ?? "") == .orderedSame
        } ?? false
      }
      switch op {
      case "--list":
        let all: [MetadataBlock] = [.streamInfo(s)] + metadata.blocks
        for (i, block) in all.enumerated() where selected(block, i) {
          if binary {
            let bytes = try block.serialized(last: i == all.count - 1)
            let skip = headerless ? (block.type == 2 ? 8 : 4) : 0
            FileHandle.standardOutput.write(Data(bytes.dropFirst(skip)))
          } else {
            for line in try describe(block, index: i, last: i == all.count - 1) { show(line) }
            if case .application(_, let data) = block {
              if dumpApplications {
                dumpBytes(data).forEach(show)
              } else {
                FileHandle.standardOutput.write(Data(data))
              }
            }
          }
        }
      case "--show-md5sum": show(hex(s.md5))
      case "--show-total-samples": show(String(s.totalSamples))
      case "--show-min-blocksize": show(String(s.minimumBlockSize))
      case "--show-max-blocksize": show(String(s.maximumBlockSize))
      case "--show-min-framesize": show(String(s.minimumFrameSize))
      case "--show-max-framesize": show(String(s.maximumFrameSize))
      case "--show-sample-rate": show(String(s.format.sampleRate))
      case "--show-bps": show(String(s.format.bitsPerSample))
      case "--show-channels": show(String(s.format.channels))
      case "--show-vendor-tag": show(vendor)
      case "--show-all-tags": fields.forEach(show)
      case "--show-tag": fields.filter(matches).forEach(show)
      case "--set-total-samples":
        guard let value, let n = UInt64(value), n < 1 << 36 else { throw FLACError.invalid(op) }
        metadata.streamInfo.totalSamples = n
      case "--set-md5sum":
        guard let value, value.utf8.count == 32, value.allSatisfy({ $0.isASCII && $0.isHexDigit })
        else {
          throw FLACError.invalid(op)
        }
        let digits = Array(value.utf8)
        metadata.streamInfo.md5 = stride(from: 0, to: 32, by: 2).map {
          UInt8(String(decoding: digits[$0..<$0 + 2], as: UTF8.self), radix: 16)!
        }
      case "--set-min-blocksize", "--set-max-blocksize", "--set-min-framesize",
        "--set-max-framesize",
        "--set-sample-rate", "--set-channels", "--set-bps":
        guard let value, let number = Int(value), number >= 0 else { throw FLACError.invalid(op) }
        switch op {
        case "--set-min-blocksize": metadata.streamInfo.minimumBlockSize = number
        case "--set-max-blocksize": metadata.streamInfo.maximumBlockSize = number
        case "--set-min-framesize": metadata.streamInfo.minimumFrameSize = number
        case "--set-max-framesize": metadata.streamInfo.maximumFrameSize = number
        default:
          metadata.streamInfo.format = try PCMFormat(
            sampleRate: op == "--set-sample-rate" ? number : s.format.sampleRate,
            channels: op == "--set-channels" ? number : s.format.channels,
            bitsPerSample: op == "--set-bps" ? number : s.format.bitsPerSample)
        }
      case "--add-seekpoint":
        guard let value else { throw FLACError.invalid(op) }
        let entries = try seekTemplate(
          [value], samples: Int(s.totalSamples), sampleRate: s.format.sampleRate)
        let idx = metadata.blocks.firstIndex(where: { $0.type == 3 })
        var samples = entries.map(\.sample)
        if let idx, case .seekTable(let pts) = metadata.blocks[idx] { samples += pts.map(\.sample) }
        let table = try MetadataBlock.seekTable(populateSeekTable(samples, bytes: readBytes(file)))
        if let idx { metadata.blocks[idx] = table } else { metadata.blocks.insert(table, at: 0) }
      case "--append":
        let data = try readBytes(appendSource ?? "-")
        var p = 0
        var index = min(numbers?.first ?? metadata.blocks.count, metadata.blocks.count)
        guard !data.isEmpty, (numbers?.count ?? 0) <= 1 else { throw FLACError.invalid(op) }
        while p < data.count {
          guard data.count - p >= 4 else { throw FLACError.truncated }
          let n = Int(data[p + 1]) << 16 | Int(data[p + 2]) << 8 | Int(data[p + 3])
          let t = data[p] & 0x7f
          guard n <= data.count - p - 4 else { throw FLACError.truncated }
          guard t != 0 && t != 3 && !(t == 4 && metadata.blocks.contains(where: { $0.type == 4 }))
          else { throw FLACError.invalid("cannot append metadata type") }
          metadata.blocks.insert(
            try MetadataBlock(type: t, payload: Array(data[p + 4..<p + 4 + n])), at: index)
          index += 1
          p += 4 + n
        }
      case "--add-padding":
        guard let value, let n = Int(value), (0...0xffffff).contains(n) else {
          throw FLACError.invalid(op)
        }
        metadata.blocks.append(.padding(n))
      case "--remove", "--remove-all":
        metadata.blocks = metadata.blocks.enumerated().compactMap { i, b in
          if op == "--remove-all" || selected(b, i + 1) { return nil }
          return b
        }
      case "--merge-padding", "--sort-padding":
        var merged: [MetadataBlock] = []
        var size = -4
        for block in metadata.blocks {
          if case .padding(let n) = block {
            size += n + 4
          } else {
            if op == "--merge-padding" && size >= 0 {
              merged.append(.padding(size))
              size = -4
            }
            merged.append(block)
          }
        }
        if size >= 0 { merged.append(.padding(size)) }
        metadata.blocks = merged
      case "--import-cuesheet-from":
        guard let value, !metadata.blocks.contains(where: { $0.type == 5 }) else {
          throw FLACError.invalid(op)
        }
        let text = String(decoding: try readBytes(value), as: UTF8.self)
        let format = s.format
        let cue = try readCueSheet(
          text, sampleRate: format.sampleRate,
          cd: format.channels <= 2 && format.bitsPerSample == 16 && format.sampleRate == 44100,
          leadOut: s.totalSamples)
        metadata.blocks.append(.cueSheet(cue))
        guard cueSeekpoints else { continue }
        let locations = cue.tracks.dropLast().flatMap { t in
          t.indices.filter { $0.number == 1 }.map { t.offset + $0.offset }
        }
        var requests = locations
        if let index = metadata.blocks.firstIndex(where: { $0.type == 3 }),
          case .seekTable(let existing) = metadata.blocks[index]
        {
          requests += existing.map(\.sample)
          metadata.blocks[index] = try .seekTable(
            populateSeekTable(requests, bytes: readBytes(file)))
        } else {
          metadata.blocks.insert(
            try .seekTable(populateSeekTable(requests, bytes: readBytes(file))), at: 0)
        }
      case "--export-cuesheet-to":
        guard let value, case .cueSheet(let cue) = metadata.blocks.first(where: { $0.type == 5 })
        else { throw FLACError.invalid(op) }
        let text = try writeCueSheet(cue, fileReference: "\"" + file + "\" FLAC")
        try writeBytes(Array(text.utf8), to: value, force: true)
      case "--export-tags-to":
        guard let value else { throw FLACError.invalid(op) }
        try writeBytes(Array(fields.map { $0 + "\n" }.joined().utf8), to: value, force: true)
      case "--import-picture-from":
        guard let value else { throw FLACError.invalid(op) }
        metadata.blocks.append(try .picture(readPicture(value)))
      case "--export-picture-to":
        guard let value,
          let picture = metadata.blocks.enumerated().compactMap({ i, b -> Picture? in
            guard selected(b, i + 1) else { return nil }
            if case .picture(let p) = b { return p }
            return nil
          }).first
        else { throw FLACError.invalid(op) }
        try writeBytes(picture.data, to: value, force: true)
      case "--scan-replay-gain", "--add-replay-gain":
        guard let trackGain else { throw FLACError.invalid(op) }
        let tags = trackGain.tags(album: albumGain)
        if op == "--scan-replay-gain" {
          tags.forEach(show)
        } else {
          let keys = Set(tags.map { String($0.prefix(while: { $0 != "=" })) })
          fields.removeAll { keys.contains(String($0.prefix(while: { $0 != "=" })).uppercased()) }
          fields += tags
          if let comment {
            metadata.blocks[comment] = .comments(vendor: vendor, fields: fields)
          } else {
            metadata.blocks.append(.comments(vendor: vendor, fields: fields))
          }
        }
      case "--set-tag", "--set-tag-from-file", "--remove-tag", "--remove-first-tag",
        "--remove-all-tags",
        "--remove-all-tags-except", "--remove-replay-gain", "--import-tags-from":
        switch op {
        case "--set-tag", "--set-tag-from-file":
          guard let value else { throw FLACError.invalid(op) }
          fields.append(try vorbisTag(value, fromFile: op == "--set-tag-from-file"))
        case "--remove-tag": fields.removeAll(where: matches)
        case "--remove-first-tag":
          if let i = fields.firstIndex(where: matches) { fields.remove(at: i) }
        case "--remove-replay-gain": fields.removeAll { $0.uppercased().hasPrefix("REPLAYGAIN_") }
        case "--remove-all-tags-except":
          let keep = Set((value ?? "").uppercased().components(separatedBy: "="))
          fields.removeAll { !keep.contains(String($0.prefix(while: { $0 != "=" })).uppercased()) }
        case "--remove-all-tags": fields.removeAll()
        default:
          guard let value, let text = String(bytes: try readBytes(value), encoding: .utf8) else {
            throw FLACError.invalid(op)
          }
          let imported = text.split(whereSeparator: \.isNewline).map(String.init)
          fields += try imported.map { try vorbisTag($0) }
        }
        if let comment {
          metadata.blocks[comment] = .comments(vendor: vendor, fields: fields)
        } else if !fields.isEmpty {
          metadata.blocks.append(.comments(vendor: vendor, fields: fields))
        }
      default: throw FLACError.unsupported(op)
      }
    }
    if original != metadata.blocks || originalInfo != metadata.streamInfo || output != nil {
      if usePadding
        && !operations.contains(where: {
          ["--add-padding", "--sort-padding", "--merge-padding"].contains($0.0)
        })
      {
        var padding = -4
        metadata.blocks.removeAll { block in
          if case .padding(let n) = block {
            padding += n + 4
            return true
          }
          return false
        }
        if padding >= 0 { metadata.blocks.append(.padding(padding)) }
        let delta = try metadata.audioOffset - metadata.encoded().count
        if case .padding(let n) = metadata.blocks.last, n + delta == -4 {
          metadata.blocks.removeLast()
        } else if case .padding(let n) = metadata.blocks.last, (0...0xffffff).contains(n + delta) {
          metadata.blocks[metadata.blocks.count - 1] = .padding(n + delta)
        } else if (4...0x1000003).contains(delta) {
          metadata.blocks.append(.padding(delta - 4))
        }
      }
      let date =
        preserveStats
        ? try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        : nil
      try FLACMetadata.edit(input: url, output: output.map { URL(fileURLWithPath: $0) }) {
        $0.streamInfo = metadata.streamInfo
        $0.blocks = metadata.blocks
      }
      if let date {
        try FileManager.default.setAttributes(
          [.modificationDate: date], ofItemAtPath: output ?? file)
      }
    }
  }
}
do {
  let command = try Command(Array(CommandLine.arguments.dropFirst()))
  var album = ReplayGain()
  var gains: [String: ReplayGain] = [:]
  if command.operations.contains(where: {
    ["--add-replay-gain", "--scan-replay-gain"].contains($0.0)
  }) {
    for file in command.files {
      let frames = try FLACDecoder.decode(readBytes(file))
      guard let format = frames.first?.format, frames.allSatisfy({ $0.format == format }) else {
        throw FLACError.invalid("ReplayGain PCM format")
      }
      let track = try ReplayGain(
        audio: PCMAudio(format: format, samples: frames.flatMap(\.samples)))
      album.combine(track)
      gains[file] = track
    }
  }
  for file in command.files { try command.run(file, trackGain: gains[file], albumGain: album) }
} catch {
  FileHandle.standardError.write(Data("metaflac: \(error)\n".utf8))
  exit(1)
}
