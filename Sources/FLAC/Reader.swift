import Foundation

/// Random sample access to native FLAC or chained Ogg FLAC. Ogg page granules index each link.
public struct FLACReader {
  private struct Link {
    let source: SeekableInput
    let header: FLACMetadata
    let count: UInt64?
    let points: [SeekPoint]
  }
  private let links: [Link]
  public var metadata: FLACMetadata { links[0].header }
  public var linkMetadata: [FLACMetadata] { links.map(\.header) }

  public init(_ bytes: [UInt8]) throws {
    try self.init(source: .memory(bytes))
  }

  /// Read at absolute byte offsets. A callback may return fewer bytes than requested.
  /// Native files read metadata on opening. Ogg files index page offsets and granules.
  public init(length: UInt64, readAt: @escaping (UInt64, Int) throws -> [UInt8]) throws {
    try self.init(source: .positioned(length: length, read: readAt))
  }

  public init(file: URL) throws {
    let handle = try FileHandle(forReadingFrom: file)
    let length = try handle.seekToEnd()
    let lock = NSLock()
    try self.init(length: length) { offset, count in
      lock.lock()
      defer { lock.unlock() }
      return try withFileIOPool {
        try handle.seek(toOffset: offset)
        return try Array(handle.read(upToCount: count) ?? Data())
      }
    }
  }

  private init(source: SeekableInput) throws {
    if try source.read(at: 0, count: 4) != Array("OggS".utf8) {
      let header = try source.metadata()
      let points =
        header.blocks.compactMap { block -> [SeekPoint]? in
          if case .seekTable(let points) = block { return points }
          return nil
        }.first ?? []
      links = [Link(source: source, header: header, count: nil, points: points)]
      return
    }
    var found: [Link] = []
    var spans: [OggBodySpan] = []
    var byteCount: UInt64 = 0
    var packetEnd: UInt64 = 0
    var positions: [(UInt64, UInt64)] = []
    func finishLink(_ granule: UInt64) throws {
      guard byteCount == packetEnd else { throw FLACError.truncated }
      let input = source.oggLink(spans: spans, length: byteCount)
      let header = try input.metadata()
      let audioOffset = UInt64(header.audioOffset)
      let points = positions.compactMap { sample, byte -> SeekPoint? in
        guard byte >= audioOffset else { return nil }
        return SeekPoint(sample: sample, offset: byte - audioOffset, samples: 0)
      }
      found.append(Link(source: input, header: header, count: granule, points: points))
    }
    let packets = OggFLACPackets()
    var offset: UInt64 = 0
    while offset < source.length {
      let size = Int(min(65536, source.length - offset))
      try packets.feed(
        source.read(at: offset, count: size),
        begin: {
          spans.removeAll(keepingCapacity: true)
          positions.removeAll(keepingCapacity: true)
          byteCount = 0
          packetEnd = 0
        }, packet: { packetEnd += UInt64($0.count) },
        bodySpan: { physical, count in
          if count > 0 {
            spans.append(OggBodySpan(logical: byteCount, physical: physical, count: count))
            byteCount += UInt64(count)
          }
        },
        pageEnd: { granule, end in
          if end {
            guard granule >= 0 else { throw FLACError.invalid("Ogg end granule") }
            try finishLink(UInt64(granule))
          } else if granule >= 0 {
            positions.append((UInt64(granule), packetEnd))
          }
        })
      offset += UInt64(size)
    }
    _ = try packets.finish {
      try finishLink(0)
      guard let last = found.last else { return false }
      return UInt64(last.header.audioOffset) == byteCount
        && last.header.streamInfo.totalSamples == 0
    }
    links = found
  }

  public func read(from sample: UInt64, count: Int) throws -> [Int32] {
    guard count >= 0 else { throw FLACError.invalid("sample count") }
    var remaining = count
    var skip = sample
    var result: [Int32] = []
    for link in links {
      if remaining == 0 { break }
      if let length = link.count, skip >= length {
        skip -= length
        continue
      }
      let header = link.header
      let point = link.points.last {
        $0.sample != .max && $0.sample <= skip
          && $0.offset < link.source.length - UInt64(header.audioOffset)
      }
      var position = point?.sample ?? 0
      var cursor = SeekableFrameCursor(
        link.source, at: UInt64(header.audioOffset) + (point?.offset ?? 0))
      while remaining > 0, let frame = try cursor.next(format: header.streamInfo.format) {
        let (end, overflow) = position.addingReportingOverflow(UInt64(frame.sampleCount))
        guard !overflow else { throw FLACError.invalid("seek point sample overflow") }
        if end > skip {
          guard frame.format == header.streamInfo.format else {
            throw FLACError.unsupported("seeking across PCM format changes in one link")
          }
          let start = Int(max(position, skip) - position)
          let take = min(remaining, frame.sampleCount - start)
          let channels = frame.format.channels
          result += frame.samples[(start * channels)..<((start + take) * channels)]
          remaining -= take
        }
        position = end
      }
      skip = 0
    }
    return result
  }
}
