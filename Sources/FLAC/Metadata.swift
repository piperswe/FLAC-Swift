import Foundation

public struct PCMFormat: Equatable, Sendable {
  public let sampleRate: Int
  public let channels: Int
  public let bitsPerSample: Int
  public init(sampleRate: Int, channels: Int, bitsPerSample: Int) throws {
    guard (1...1_048_575).contains(sampleRate), (1...8).contains(channels),
      (4...32).contains(bitsPerSample)
    else { throw FLACError.invalid("PCM format") }
    self.sampleRate = sampleRate
    self.channels = channels
    self.bitsPerSample = bitsPerSample
  }
}

public struct StreamInfo: Equatable, Sendable {
  public var format: PCMFormat
  public var minimumBlockSize, maximumBlockSize, minimumFrameSize, maximumFrameSize: Int
  public var totalSamples: UInt64
  public var md5: [UInt8]
}

public struct SeekPoint: Equatable, Sendable {
  public var sample, offset: UInt64
  public var samples: UInt16
  public init(sample: UInt64, offset: UInt64, samples: UInt16) {
    self.sample = sample
    self.offset = offset
    self.samples = samples
  }
}

public struct Picture: Equatable, Sendable {
  public var type, width, height, depth, colors: UInt32
  @_spi(Native) public var mimeBytes: [UInt8]
  @_spi(Native) public var descriptionBytes: [UInt8]
  public var mimeType: String {
    get { String(decoding: mimeBytes, as: UTF8.self) }
    set { mimeBytes = Array(newValue.utf8) }
  }
  public var description: String {
    get { String(decoding: descriptionBytes, as: UTF8.self) }
    set { descriptionBytes = Array(newValue.utf8) }
  }
  public var data: [UInt8]
  public init(
    type: UInt32, mimeType: String, description: String, width: UInt32,
    height: UInt32, depth: UInt32, colors: UInt32, data: [UInt8]
  ) {
    self.init(
      type: type, mimeBytes: Array(mimeType.utf8), descriptionBytes: Array(description.utf8),
      width: width, height: height, depth: depth, colors: colors, data: data)
  }
  @_spi(Native) public init(
    type: UInt32, mimeBytes: [UInt8], descriptionBytes: [UInt8], width: UInt32,
    height: UInt32, depth: UInt32, colors: UInt32, data: [UInt8]
  ) {
    self.type = type
    self.mimeBytes = mimeBytes
    self.descriptionBytes = descriptionBytes
    self.width = width
    self.height = height
    self.depth = depth
    self.colors = colors
    self.data = data
  }
}

public enum MetadataBlock: Equatable, Sendable {
  case streamInfo(StreamInfo)
  case padding(Int)
  case application(id: UInt32, data: [UInt8])
  case seekTable([SeekPoint])
  case comments(vendor: String, fields: [String])
  case cueSheet(CueSheet)
  case picture(Picture)
  case unknown(type: UInt8, data: [UInt8])

  public var type: UInt8 {
    switch self {
    case .streamInfo: return 0
    case .padding: return 1
    case .application: return 2
    case .seekTable: return 3
    case .comments: return 4
    case .cueSheet: return 5
    case .picture: return 6
    case .unknown(let type, _): return type
    }
  }

  public init(type: UInt8, payload: [UInt8]) throws {
    var r = BitReader(payload)
    func text(_ count: Int) throws -> String {
      guard let string = String(bytes: try r.octets(count), encoding: .utf8) else {
        throw FLACError.invalid("metadata text")
      }
      return string
    }
    func littleLength() throws -> Int {
      guard let length = Int(exactly: UInt32(try r.read(32)).byteSwapped) else {
        throw FLACError.invalid("comment length")
      }
      return length
    }
    switch type {
    case 0:
      guard payload.count == 34 else { throw FLACError.invalid("STREAMINFO length") }
      let lo = try r.integer(16)
      let hi = try r.integer(16)
      let minFrame = try r.integer(24)
      let maxFrame = try r.integer(24)
      let format = try PCMFormat(
        sampleRate: r.integer(20), channels: r.integer(3) + 1,
        bitsPerSample: r.integer(5) + 1)
      guard lo >= 16, hi >= lo else { throw FLACError.invalid("block size range") }
      self = .streamInfo(
        try StreamInfo(
          format: format, minimumBlockSize: lo, maximumBlockSize: hi,
          minimumFrameSize: minFrame, maximumFrameSize: maxFrame, totalSamples: r.read(36),
          md5: r.octets(16)))
    case 1: self = .padding(payload.count)
    case 2: self = .application(id: UInt32(try r.read(32)), data: Array(payload.dropFirst(4)))
    case 3:
      guard payload.count % 18 == 0 else { throw FLACError.invalid("SEEKTABLE length") }
      var points: [SeekPoint] = []
      while r.remaining > 0 {
        points.append(
          try SeekPoint(sample: r.read(64), offset: r.read(64), samples: UInt16(r.read(16))))
      }
      self = .seekTable(points)
    case 4:
      let vendor = try text(littleLength())
      let count = try littleLength()
      guard count <= r.remaining / 32 else { throw FLACError.invalid("comment count") }
      var fields: [String] = []
      for _ in 0..<count { fields.append(try text(littleLength())) }
      self = .comments(vendor: vendor, fields: fields)
    case 5: self = .cueSheet(try CueSheet(payload: payload))
    case 6:
      let kind = UInt32(try r.read(32))
      let mime = try r.octets(r.integer(32))
      let description = try r.octets(r.integer(32))
      self = .picture(
        try Picture(
          type: kind, mimeBytes: mime, descriptionBytes: description,
          width: UInt32(r.read(32)), height: UInt32(r.read(32)), depth: UInt32(r.read(32)),
          colors: UInt32(r.read(32)), data: r.octets(r.integer(32))))
    case 127: throw FLACError.invalid("reserved metadata type")
    default: self = .unknown(type: type, data: payload)
    }
  }

  public func payload() throws -> [UInt8] {
    var w = BitWriter()
    func sizedBytes(_ bytes: [UInt8], little: Bool) throws {
      guard let length = UInt32(exactly: bytes.count) else {
        throw FLACError.invalid("string length")
      }
      w.put(little ? length.byteSwapped : length, 32)
      w.bytes += bytes
    }
    switch self {
    case .streamInfo(let s):
      guard s.totalSamples < 1 << 36 else { throw FLACError.invalid("total samples") }
      guard (16...65535).contains(s.minimumBlockSize),
        (s.minimumBlockSize...65535).contains(s.maximumBlockSize),
        (0...0xffffff).contains(s.minimumFrameSize), (0...0xffffff).contains(s.maximumFrameSize),
        s.md5.count == 16
      else { throw FLACError.invalid("STREAMINFO sizes") }
      w.put(s.minimumBlockSize, 16)
      w.put(s.maximumBlockSize, 16)
      w.put(s.minimumFrameSize, 24)
      w.put(s.maximumFrameSize, 24)
      w.put(s.format.sampleRate, 20)
      w.put(s.format.channels - 1, 3)
      w.put(s.format.bitsPerSample - 1, 5)
      w.put(s.totalSamples, 36)
      w.bytes += s.md5
    case .padding(let size):
      guard (0...0xffffff).contains(size) else { throw FLACError.invalid("padding length") }
      return Array(repeating: 0, count: size)
    case .application(let id, let data):
      w.put(id, 32)
      w.bytes += data
    case .seekTable(let points):
      for p in points {
        w.put(p.sample, 64)
        w.put(p.offset, 64)
        w.put(p.samples, 16)
      }
    case .comments(let vendor, let fields):
      try sizedBytes(Array(vendor.utf8), little: true)
      guard let count = UInt32(exactly: fields.count) else {
        throw FLACError.invalid("comment count")
      }
      w.put(count.byteSwapped, 32)
      for field in fields { try sizedBytes(Array(field.utf8), little: true) }
    case .picture(let p):
      w.put(p.type, 32)
      try sizedBytes(p.mimeBytes, little: false)
      try sizedBytes(p.descriptionBytes, little: false)
      for v in [p.width, p.height, p.depth, p.colors] { w.put(v, 32) }
      w.put(p.data.count, 32)
      w.bytes += p.data
    case .cueSheet(let sheet): return try sheet.payload()
    case .unknown(let t, let data):
      guard (7...126).contains(t) else { throw FLACError.invalid("unknown metadata type") }
      return data
    }
    return w.bytes
  }

  public func serialized(last: Bool) throws -> [UInt8] {
    let bytes = try payload()
    guard bytes.count <= 0xffffff else { throw FLACError.invalid("metadata length") }
    var w = BitWriter()
    w.put(type | (last ? 128 : 0), 8)
    w.put(bytes.count, 24)
    return w.bytes + bytes
  }
}

// ID3v2 stores its payload length in four big-endian, seven-bit digits.
func leadingTagLength<Bytes: Collection>(_ header: Bytes) throws -> Int where Bytes.Element == UInt8 {
  guard header.starts(with: "ID3".utf8) else { return 0 }
  let size = header.dropFirst(6).prefix(4)
  guard size.count == 4 else { throw FLACError.truncated }
  var length = 0
  for digit in size {
    guard digit < 128 else { throw FLACError.invalid("ID3v2 length") }
    length = length * 128 + Int(digit)
  }
  return 10 + length
}

public struct FLACMetadata: Sendable {
  public var streamInfo: StreamInfo
  public var blocks: [MetadataBlock]
  public let audioOffset: Int
  @_spi(Native) public let leadingTag: [UInt8]
  public init(_ data: [UInt8]) throws {
    let start = try leadingTagLength(data)
    guard data.count >= start + 4 else { throw FLACError.truncated }
    guard data[start..<(start + 4)].elementsEqual("fLaC".utf8) else { throw FLACError.invalid("FLAC marker") }
    leadingTag = Array(data.prefix(start))
    var r = BitReader(data, at: start + 4)
    var result: [MetadataBlock] = []
    var last = false
    while !last {
      last = try r.read(1) == 1
      let type = UInt8(try r.read(7))
      guard (type == 0) == result.isEmpty else { throw FLACError.invalid("STREAMINFO position") }
      result.append(try MetadataBlock(type: type, payload: r.octets(r.integer(24))))
    }
    guard case .streamInfo(let info) = result[0] else {
      throw FLACError.invalid("missing STREAMINFO")
    }
    streamInfo = info
    blocks = Array(result.dropFirst())
    audioOffset = r.offset
  }
  /// Combine adjacent padding blocks. The merged size includes their reclaimed four-byte headers.
  public mutating func mergePadding() throws {
    var merged: [MetadataBlock] = []
    for block in blocks {
      if case .padding(let right) = block {
        guard right >= 0 else { throw FLACError.invalid("padding length") }
        if case .padding(let left) = merged.last {
          guard right <= Int.max - 4, left <= Int.max - 4 - right else {
            throw FLACError.invalid("padding length")
          }
          merged[merged.count - 1] = .padding(left + 4 + right)
          continue
        }
      }
      merged.append(block)
    }
    blocks = merged
  }

  /// Move padding to the end, retaining the relative order of all other metadata.
  public mutating func sortPadding() throws {
    var sorted = self
    sorted.blocks = blocks.filter { $0.type != 1 } + blocks.filter { $0.type == 1 }
    try sorted.mergePadding()
    blocks = sorted.blocks
  }

  /// Resize trailing padding to retain the original audio offset when possible.
  /// Call after editing the chain and before serializing it.
  public mutating func adjustPadding() throws {
    var size = leadingTag.count + 42
    for block in blocks {
      let length: Int
      if case .padding(let count) = block {
        length = count
      } else {
        length = try block.payload().count
      }
      guard length >= 0, length <= Int.max - 4, size <= Int.max - length - 4 else {
        throw FLACError.invalid("metadata length")
      }
      size += 4 + length
    }
    let delta = audioOffset - size
    if case .padding(let count) = blocks.last {
      let adjusted = count + delta
      if adjusted == -4 {
        blocks.removeLast()
      } else if adjusted >= 0 {
        blocks[blocks.count - 1] = .padding(adjusted)
      }
    } else if delta >= 4 {
      blocks.append(.padding(delta - 4))
    }
  }

  public func encoded() throws -> [UInt8] {
    guard blocks.allSatisfy({ $0.type != 0 }) else {
      throw FLACError.invalid("duplicate STREAMINFO")
    }
    // Merged padding may exceed a FLAC block's 24-bit length until the chain is written.
    let writable = blocks.map { block in
      if case .padding(let length) = block { return MetadataBlock.padding(min(length, 0xffffff)) }
      return block
    }
    return try leadingTag + encodeHeader(info: streamInfo, blocks: writable)
  }
  static func readHeader(_ file: FileHandle) throws -> Data {
    try readHeader { n in
      var data = Data()
      while data.count < n {
        guard let chunk = try file.read(upToCount: n - data.count), !chunk.isEmpty else {
          throw FLACError.truncated
        }
        data.append(chunk)
      }
      return data
    }
  }

  static func readHeader(_ read: (Int) throws -> Data) throws -> Data {
    var header = try read(4)
    if header.starts(with: "ID3".utf8) {
      header.append(try read(6))
      let end = try leadingTagLength(header)
      while header.count < end {
        header.append(try read(min(65536, end - header.count)))
      }
      header.append(try read(4))
    }
    guard header.suffix(4).elementsEqual("fLaC".utf8) else { throw FLACError.invalid("native FLAC marker") }
    while true {
      let block = try read(4)
      header.append(block)
      let length = block.dropFirst().reduce(0) { ($0 << 8) | Int($1) }
      header.append(try read(length))
      if block[0] & 128 != 0 { return header }
    }
  }

  /// Read the first link's metadata without loading the audio payload.
  public init(file url: URL) throws {
    let input = try FileHandle(forReadingFrom: url)
    defer { try? input.close() }
    guard let magic = try input.read(upToCount: 4), magic.count == 4 else {
      throw FLACError.truncated
    }
    try input.seek(toOffset: 0)
    if magic.elementsEqual("OggS".utf8) {
      enum Done: Error { case header }
      var first: FLACMetadata?
      let decoder = FLACDecoder(onMetadata: {
        first = $0
        throw Done.header
      }) { _ in }
      do {
        while let chunk = try input.read(upToCount: 8192), !chunk.isEmpty {
          try decoder.feed(Array(chunk))
        }
        try decoder.finish()
      } catch Done.header {}
      guard let first else { throw FLACError.truncated }
      self = first
    } else {
      try self.init(Array(Self.readHeader(input)))
    }
  }

  public static func edit(
    input: URL, output: URL? = nil, _ modify: (inout FLACMetadata) throws -> Void
  ) throws {
    let source = try FileHandle(forReadingFrom: input)
    defer { try? source.close() }
    let original = try readHeader(source)
    var metadata = try FLACMetadata(Array(original))
    try modify(&metadata)
    let header = Data(try metadata.encoded())
    if output == nil && header.count == original.count {
      let file = try FileHandle(forUpdating: input)
      defer { try? file.close() }
      do {
        try file.write(contentsOf: header)
        try file.synchronize()
      } catch {
        try file.seek(toOffset: 0)
        try file.write(contentsOf: original)
        try file.synchronize()
        throw error
      }
    } else {
      try replaceFile(at: output ?? input.resolvingSymlinksInPath()) { file in
        try file.write(contentsOf: header)
        while let chunk = try source.read(upToCount: 131072), !chunk.isEmpty {
          try file.write(contentsOf: chunk)
        }
      }
    }
  }
}

func encodeHeader(info: StreamInfo, blocks: [MetadataBlock]) throws -> [UInt8] {
  let all: [MetadataBlock] = [.streamInfo(info)] + blocks
  var bytes: [UInt8] = [102, 76, 97, 67]
  for (i, block) in all.enumerated() { bytes += try block.serialized(last: i == all.count - 1) }
  return bytes
}
