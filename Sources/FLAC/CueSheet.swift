public struct CueSheet: Equatable, Sendable {
  public struct Index: Equatable, Sendable {
    public var offset: UInt64
    public var number: UInt8
    public init(offset: UInt64, number: UInt8) {
      self.offset = offset
      self.number = number
    }
  }
  public struct Track: Equatable, Sendable {
    public var offset: UInt64
    public var number: UInt8
    public var isrc: [UInt8]
    public var isData, preEmphasis: Bool
    public var indices: [Index]
    public init(
      offset: UInt64, number: UInt8, isrc: [UInt8] = [], isData: Bool = false,
      preEmphasis: Bool = false, indices: [Index] = []
    ) {
      self.offset = offset
      self.number = number
      self.isrc = isrc
      self.isData = isData
      self.preEmphasis = preEmphasis
      self.indices = indices
    }
  }
  public var catalog: [UInt8]
  public var leadIn: UInt64
  public var isCD: Bool
  public var tracks: [Track]
  public init(catalog: [UInt8] = [], leadIn: UInt64 = 0, isCD: Bool = false, tracks: [Track]) {
    self.catalog = catalog
    self.leadIn = leadIn
    self.isCD = isCD
    self.tracks = tracks
  }
  init(payload: [UInt8]) throws {
    var r = BitReader(payload)
    catalog = Array(try r.octets(128).prefix { $0 != 0 })
    leadIn = try r.read(64)
    isCD = try r.read(1) == 1
    _ = try r.read(7)
    _ = try r.octets(258)
    tracks = []
    for _ in 0..<(try r.integer(8)) {
      let offset = try r.read(64)
      let number = UInt8(try r.read(8))
      let isrc = Array(try r.octets(12).prefix { $0 != 0 })
      let data = try r.read(1) == 1
      let pre = try r.read(1) == 1
      _ = try r.read(6)
      _ = try r.octets(13)
      var indices: [Index] = []
      for _ in 0..<(try r.integer(8)) {
        indices.append(try Index(offset: r.read(64), number: UInt8(r.read(8))))
        _ = try r.octets(3)
      }
      tracks.append(
        Track(
          offset: offset, number: number, isrc: isrc, isData: data, preEmphasis: pre,
          indices: indices))
    }
    guard r.remaining == 0 else { throw FLACError.invalid("CUESHEET length") }
  }
  func payload() throws -> [UInt8] {
    var w = BitWriter()
    func padded(_ bytes: [UInt8], count: Int) throws -> [UInt8] {
      guard bytes.count <= count else { throw FLACError.invalid("CUESHEET text length") }
      return bytes + Array(repeating: 0, count: count - bytes.count)
    }
    guard tracks.count <= 255 else { throw FLACError.invalid("CUESHEET track count") }
    w.bytes = try padded(catalog, count: 128)
    w.put(leadIn, 64)
    w.put(isCD ? 128 : 0, 8)
    w.bytes += Array(repeating: 0, count: 258)
    w.put(tracks.count, 8)
    for t in tracks {
      guard t.indices.count <= 255 else { throw FLACError.invalid("CUESHEET index count") }
      w.put(t.offset, 64)
      w.put(t.number, 8)
      w.bytes += try padded(t.isrc, count: 12)
      w.put((t.isData ? 128 : 0) | (t.preEmphasis ? 64 : 0), 8)
      w.bytes += Array(repeating: 0, count: 13)
      w.put(t.indices.count, 8)
      for i in t.indices {
        w.put(i.offset, 64)
        w.put(i.number, 8)
        w.put(0, 24)
      }
    }
    return w.bytes
  }
}
