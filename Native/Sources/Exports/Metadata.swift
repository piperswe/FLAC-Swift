import CFLAC
import FLAC
import Foundation

public typealias MetadataPointer = UnsafeMutablePointer<FLAC__StreamMetadata>
typealias Entry = FLAC__StreamMetadata_VorbisComment_Entry
private let vendor = Array("reference libFLAC 1.5.0 20250211".utf8)
func cBytes(_ bytes: [UInt8]) -> UnsafeMutablePointer<UInt8>? {
  guard let raw = calloc(bytes.count + 1, 1) else { return nil }
  let pointer = raw.assumingMemoryBound(to: UInt8.self)
  if !bytes.isEmpty {
    bytes.withUnsafeBufferPointer { pointer.update(from: $0.baseAddress!, count: $0.count) }
  }
  return pointer
}

func fillStreamInfo(_ output: inout FLAC__StreamMetadata_StreamInfo, _ s: StreamInfo) {
  output.min_blocksize = UInt32(s.minimumBlockSize)
  output.max_blocksize = UInt32(s.maximumBlockSize)
  output.min_framesize = UInt32(s.minimumFrameSize)
  output.max_framesize = UInt32(s.maximumFrameSize)
  output.channels = UInt32(s.format.channels)
  output.bits_per_sample = UInt32(s.format.bitsPerSample)
  output.sample_rate = UInt32(s.format.sampleRate)
  output.total_samples = s.totalSamples
  withUnsafeMutableBytes(of: &output.md5sum) { $0.copyBytes(from: s.md5) }
}

func swiftBlock(_ p: UnsafePointer<FLAC__StreamMetadata>) throws -> MetadataBlock {
  let m = p.pointee
  switch m.type {
  case FLAC__METADATA_TYPE_STREAMINFO:
    let info = m.data.stream_info
    var payload: [UInt8] = []
    func put(_ v: UInt64, _ bytes: Int) {
      for i in (0..<bytes).reversed() { payload.append(UInt8(truncatingIfNeeded: v >> (8 * i))) }
    }
    put(UInt64(info.min_blocksize), 2)
    put(UInt64(info.max_blocksize), 2)
    put(UInt64(info.min_framesize), 3)
    put(UInt64(info.max_framesize), 3)
    guard (1...8).contains(info.channels), (4...32).contains(info.bits_per_sample),
      info.total_samples < 1 << 36
    else {
      throw FLACError.invalid("C STREAMINFO format")
    }
    let packed =
      UInt64(info.sample_rate) << 44 | UInt64(info.channels - 1) << 41 | UInt64(
        info.bits_per_sample - 1) << 36 | info.total_samples
    put(packed, 8)
    payload += withUnsafeBytes(of: info.md5sum, Array.init)
    return try MetadataBlock(type: 0, payload: payload)
  case FLAC__METADATA_TYPE_CUESHEET:
    let c = m.data.cue_sheet
    let tracks = UnsafeBufferPointer(start: c.tracks, count: Int(c.num_tracks)).map { t in
      CueSheet.Track(
        offset: t.offset, number: t.number,
        isrc: withUnsafeBytes(of: t.isrc) { Array($0.prefix(while: { $0 != 0 })) },
        isData: t.type != 0, preEmphasis: t.pre_emphasis != 0,
        indices: UnsafeBufferPointer(start: t.indices, count: Int(t.num_indices)).map {
          CueSheet.Index(offset: $0.offset, number: $0.number)
        })
    }
    return .cueSheet(
      CueSheet(
        catalog: withUnsafeBytes(of: c.media_catalog_number) {
          Array($0.prefix(while: { $0 != 0 }))
        },
        leadIn: c.lead_in, isCD: c.is_cd != 0, tracks: tracks))
  case FLAC__METADATA_TYPE_PADDING: return .padding(Int(m.length))
  case FLAC__METADATA_TYPE_VORBIS_COMMENT:
    let vc = m.data.vorbis_comment
    func text(_ entry: Entry) -> String {
      String(
        decoding: UnsafeBufferPointer(start: entry.entry, count: Int(entry.length)), as: UTF8.self)
    }
    return .comments(
      vendor: text(vc.vendor_string),
      fields: UnsafeBufferPointer(start: vc.comments, count: Int(vc.num_comments)).map(text))
  case FLAC__METADATA_TYPE_APPLICATION:
    guard m.length >= 4 else { throw FLACError.invalid("application length") }
    let app = m.data.application
    let id = withUnsafeBytes(of: app.id) { $0.reduce(UInt32(0)) { $0 << 8 | UInt32($1) } }
    return .application(
      id: id, data: Array(UnsafeBufferPointer(start: app.data, count: Int(m.length) - 4)))
  case FLAC__METADATA_TYPE_SEEKTABLE:
    let table = m.data.seek_table
    return .seekTable(
      try UnsafeBufferPointer(start: table.points, count: Int(table.num_points)).map {
        guard let samples = UInt16(exactly: $0.frame_samples) else {
          throw FLACError.invalid("seek point samples")
        }
        return SeekPoint(sample: $0.sample_number, offset: $0.stream_offset, samples: samples)
      })
  case FLAC__METADATA_TYPE_PICTURE:
    let p = m.data.picture
    return .picture(
      Picture(
        type: p.type.rawValue, mimeType: String(cString: p.mime_type),
        description: String(cString: p.description),
        width: p.width, height: p.height, depth: p.depth, colors: p.colors,
        data: Array(UnsafeBufferPointer(start: p.data, count: Int(p.data_length)))))
  default:
    guard (7...126).contains(m.type.rawValue) else {
      throw FLACError.unsupported("C metadata type")
    }
    return .unknown(
      type: UInt8(m.type.rawValue),
      data: Array(UnsafeBufferPointer(start: m.data.unknown.data, count: Int(m.length))))
  }
}

@_cdecl("FLAC__metadata_object_new")
public func newMetadata(_ type: FLAC__MetadataType) -> MetadataPointer? {
  guard type.rawValue < 127, let raw = calloc(1, MemoryLayout<FLAC__StreamMetadata>.stride) else {
    return nil
  }
  let p = raw.assumingMemoryBound(to: FLAC__StreamMetadata.self)
  p.pointee.type = type
  switch type {
  case FLAC__METADATA_TYPE_STREAMINFO: p.pointee.length = 34
  case FLAC__METADATA_TYPE_APPLICATION: p.pointee.length = 4
  case FLAC__METADATA_TYPE_CUESHEET: p.pointee.length = 396
  case FLAC__METADATA_TYPE_VORBIS_COMMENT:
    guard let text = cBytes(vendor) else {
      free(raw)
      return nil
    }
    p.pointee.data.vorbis_comment.vendor_string = Entry(length: UInt32(vendor.count), entry: text)
    p.pointee.length = UInt32(vendor.count + 8)
  case FLAC__METADATA_TYPE_PICTURE:
    p.pointee.length = 32
    p.pointee.data.picture.mime_type = strdup("")
    p.pointee.data.picture.description = cBytes([])
  default: break
  }
  return p
}
@_cdecl("FLAC__metadata_object_delete")
public func deleteMetadata(_ p: MetadataPointer?) {
  guard let p else { return }
  switch p.pointee.type {
  case FLAC__METADATA_TYPE_VORBIS_COMMENT:
    let v = p.pointee.data.vorbis_comment
    free(v.vendor_string.entry)
    for e in UnsafeBufferPointer(start: v.comments, count: Int(v.num_comments)) { free(e.entry) }
    free(v.comments)
  case FLAC__METADATA_TYPE_APPLICATION: free(p.pointee.data.application.data)
  case FLAC__METADATA_TYPE_SEEKTABLE: free(p.pointee.data.seek_table.points)
  case FLAC__METADATA_TYPE_PICTURE:
    let pic = p.pointee.data.picture
    free(pic.mime_type)
    free(pic.description)
    free(pic.data)
  case FLAC__METADATA_TYPE_CUESHEET:
    let cue = p.pointee.data.cue_sheet
    for track in UnsafeBufferPointer(start: cue.tracks, count: Int(cue.num_tracks)) {
      free(track.indices)
    }
    free(cue.tracks)
  case FLAC__METADATA_TYPE_STREAMINFO, FLAC__METADATA_TYPE_PADDING: break
  default: free(p.pointee.data.unknown.data)
  }
  free(p)
}

@_cdecl("FLAC__metadata_object_vorbiscomment_entry_from_name_value_pair")
public func commentEntry(
  _ entry: UnsafeMutablePointer<FLAC__StreamMetadata_VorbisComment_Entry>?,
  _ name: UnsafePointer<CChar>?, _ value: UnsafePointer<CChar>?
) -> Int32 {
  guard let entry, let name, let value, let text = String(validatingCString: value) else {
    return 0
  }
  let key = Array(String(cString: name).utf8)
  guard key.allSatisfy({ (32...125).contains($0) && $0 != 61 }) else { return 0 }
  let bytes = key + [61] + text.utf8
  guard let size = UInt32(exactly: bytes.count), let storage = cBytes(bytes) else { return 0 }
  entry.pointee = Entry(length: size, entry: storage)
  return 1
}

@_cdecl("FLAC__metadata_object_vorbiscomment_append_comment")
public func appendComment(
  _ p: MetadataPointer?, _ entry: FLAC__StreamMetadata_VorbisComment_Entry, _ copy: Int32
) -> Int32 {
  guard let p, p.pointee.type == FLAC__METADATA_TYPE_VORBIS_COMMENT, let input = entry.entry,
    UInt64(p.pointee.length) + UInt64(entry.length) + 4 <= UInt32.max
  else { return 0 }
  var vc = p.pointee.data.vorbis_comment
  let count = Int(vc.num_comments)
  guard let raw = realloc(vc.comments, (count + 1) * MemoryLayout<Entry>.stride) else { return 0 }
  vc.comments = raw.assumingMemoryBound(to: Entry.self)
  p.pointee.data.vorbis_comment = vc
  let storage: UnsafeMutablePointer<UInt8>?
  if copy != 0 {
    storage = cBytes(Array(UnsafeBufferPointer(start: input, count: Int(entry.length))))
  } else {
    storage = input
  }
  guard let storage else { return 0 }
  vc.comments[count] = Entry(length: entry.length, entry: storage)
  vc.num_comments += 1
  p.pointee.data.vorbis_comment = vc
  p.pointee.length += 4 + entry.length
  return 1
}

@_cdecl("FLAC__metadata_get_streaminfo")
public func getStreamInfo(_ filename: UnsafePointer<CChar>?, _ output: MetadataPointer?) -> Int32 {
  guard let filename, let output else { return 0 }
  do {
    let data = try Data(
      contentsOf: URL(fileURLWithPath: String(cString: filename)), options: .mappedIfSafe)
    var info: StreamInfo?
    if data.starts(with: [79, 103, 103, 83]) {
      enum Stop: Error { case found }
      let decoder = FLACDecoder(onMetadata: {
        info = $0.streamInfo
        throw Stop.found
      }) { _ in }
      do { try decoder.feed(Array(data)) } catch Stop.found {}
    } else {
      info = try FLACMetadata(Array(data)).streamInfo
    }
    guard let info else { return 0 }
    output.pointee = FLAC__StreamMetadata()
    output.pointee.type = FLAC__METADATA_TYPE_STREAMINFO
    output.pointee.length = 34
    fillStreamInfo(&output.pointee.data.stream_info, info)
    return 1
  } catch { return 0 }
}

func nativeBlock(_ block: MetadataBlock, last: Bool = false) throws -> MetadataPointer {
  guard let p = newMetadata(FLAC__MetadataType(rawValue: UInt32(block.type))) else {
    throw FLACError.invalid("metadata allocation")
  }
  do {
    switch block {
    case .streamInfo(let info): fillStreamInfo(&p.pointee.data.stream_info, info)
    case .padding: break
    case .application(let id, let bytes):
      withUnsafeMutableBytes(of: &p.pointee.data.application.id) { buffer in
        for i in 0..<4 { buffer[i] = UInt8(truncatingIfNeeded: id >> ((3 - i) * 8)) }
      }
      p.pointee.data.application.data = bytes.isEmpty ? nil : cBytes(bytes)
    case .unknown(_, let data): p.pointee.data.unknown.data = data.isEmpty ? nil : cBytes(data)
    case .seekTable(let points):
      if !points.isEmpty {
        guard let raw = calloc(points.count, MemoryLayout<FLAC__StreamMetadata_SeekPoint>.stride)
        else { throw FLACError.invalid("seek point allocation") }
        let data = raw.assumingMemoryBound(to: FLAC__StreamMetadata_SeekPoint.self)
        p.pointee.data.seek_table.points = data
        p.pointee.data.seek_table.num_points = UInt32(points.count)
        for (i, v) in points.enumerated() {
          data[i].sample_number = v.sample
          data[i].stream_offset = v.offset
          data[i].frame_samples = UInt32(v.samples)
        }
      }
    case .comments(let v, let fields):
      let text = Array(v.utf8)
      free(p.pointee.data.vorbis_comment.vendor_string.entry)
      p.pointee.data.vorbis_comment.vendor_string = Entry(
        length: UInt32(text.count), entry: cBytes(text))
      for field in fields {
        let bytes = Array(field.utf8)
        let e = Entry(length: UInt32(bytes.count), entry: cBytes(bytes))
        guard appendComment(p, e, 0) == 1 else {
          free(e.entry)
          throw FLACError.invalid("comment allocation")
        }
      }
    case .picture(let pic):
      var dest = p.pointee.data.picture
      free(dest.mime_type)
      free(dest.description)
      dest.mime_type = strdup(pic.mimeType)
      dest.description = cBytes(Array(pic.description.utf8))
      dest.type = FLAC__StreamMetadata_Picture_Type(rawValue: pic.type)
      dest.width = pic.width
      dest.height = pic.height
      dest.depth = pic.depth
      dest.colors = pic.colors
      dest.data = cBytes(pic.data)
      dest.data_length = UInt32(pic.data.count)
      p.pointee.data.picture = dest
    case .cueSheet(let cue):
      var c = p.pointee.data.cue_sheet
      c.lead_in = cue.leadIn
      c.is_cd = cue.isCD ? 1 : 0
      withUnsafeMutableBytes(of: &c.media_catalog_number) {
        $0.copyBytes(from: cue.catalog.prefix(128))
      }
      if !cue.tracks.isEmpty {
        guard
          let raw = calloc(
            cue.tracks.count, MemoryLayout<FLAC__StreamMetadata_CueSheet_Track>.stride)
        else { throw FLACError.invalid("cue allocation") }
        c.tracks = raw.assumingMemoryBound(to: FLAC__StreamMetadata_CueSheet_Track.self)
        c.num_tracks = UInt32(cue.tracks.count)
      }
      p.pointee.data.cue_sheet = c
      for (i, t) in cue.tracks.enumerated() {
        var track = c.tracks[i]
        track.offset = t.offset
        track.number = t.number
        track.type = t.isData ? 1 : 0
        track.pre_emphasis = t.preEmphasis ? 1 : 0
        withUnsafeMutableBytes(of: &track.isrc) { $0.copyBytes(from: t.isrc.prefix(12)) }
        if !t.indices.isEmpty {
          guard
            let raw = calloc(
              t.indices.count, MemoryLayout<FLAC__StreamMetadata_CueSheet_Index>.stride)
          else { throw FLACError.invalid("cue index allocation") }
          track.indices = raw.assumingMemoryBound(to: FLAC__StreamMetadata_CueSheet_Index.self)
          track.num_indices = UInt8(t.indices.count)
          for (j, v) in t.indices.enumerated() {
            track.indices[j].offset = v.offset
            track.indices[j].number = v.number
          }
        }
        c.tracks[i] = track
      }
    }
    p.pointee.is_last = last ? 1 : 0
    p.pointee.length = UInt32(try block.payload().count)
    return p
  } catch {
    deleteMetadata(p)
    throw error
  }
}

@_cdecl("FLAC__metadata_object_clone")
public func cloneBlock(_ input: UnsafePointer<FLAC__StreamMetadata>) -> MetadataPointer? {
  if input.pointee.type == FLAC__METADATA_TYPE_STREAMINFO {
    let p = newMetadata(FLAC__METADATA_TYPE_STREAMINFO)
    p?.pointee = input.pointee
    return p
  }
  return try? nativeBlock(swiftBlock(input), last: input.pointee.is_last != 0)
}
@_cdecl("FLAC__metadata_object_is_equal")
public func equalBlocks(
  _ a: UnsafePointer<FLAC__StreamMetadata>, _ b: UnsafePointer<FLAC__StreamMetadata>
) -> Int32 {
  guard a.pointee.type == b.pointee.type, a.pointee.is_last == b.pointee.is_last,
    a.pointee.length == b.pointee.length
  else { return 0 }
  if a.pointee.type == FLAC__METADATA_TYPE_STREAMINFO {
    let x = a.pointee.data.stream_info
    let y = b.pointee.data.stream_info
    guard x.min_blocksize == y.min_blocksize, x.max_blocksize == y.max_blocksize,
      x.min_framesize == y.min_framesize, x.max_framesize == y.max_framesize,
      x.channels == y.channels, x.bits_per_sample == y.bits_per_sample,
      x.sample_rate == y.sample_rate, x.total_samples == y.total_samples
    else { return 0 }
    return withUnsafeBytes(of: x.md5sum) { left in
      withUnsafeBytes(of: y.md5sum) { left.elementsEqual($0) ? 1 : 0 }
    }
  }
  do { return try swiftBlock(a) == swiftBlock(b) ? 1 : 0 } catch { return 0 }
}
@_cdecl("FLAC__metadata_object_get_raw")
public func getRaw(_ p: UnsafePointer<FLAC__StreamMetadata>) -> UnsafeMutablePointer<UInt8>? {
  guard let bytes = try? swiftBlock(p).serialized(last: p.pointee.is_last != 0),
    bytes.count == Int(p.pointee.length) + 4
  else { return nil }
  return cBytes(bytes)
}
@_cdecl("FLAC__metadata_object_set_raw")
public func setRaw(_ p: UnsafeMutablePointer<UInt8>?, _ length: UInt32) -> MetadataPointer? {
  guard let p, length >= 4, Int(p[1]) << 16 | Int(p[2]) << 8 | Int(p[3]) == Int(length) - 4 else {
    return nil
  }
  return try? nativeBlock(
    MetadataBlock(
      type: p[0] & 127, payload: Array(UnsafeBufferPointer(start: p + 4, count: Int(length) - 4))),
    last: p[0] & 128 != 0)
}

func readHeader(_ url: URL) throws -> FLACMetadata {
  enum Stop: Error { case header }
  var result: FLACMetadata?
  let decoder = FLACDecoder(onMetadata: {
    result = $0
    throw Stop.header
  }) { _ in }
  let file = try FileHandle(forReadingFrom: url)
  defer { try? file.close() }
  do {
    while let data = try file.read(upToCount: 65536), !data.isEmpty {
      try decoder.feed(Array(data))
    }
  } catch Stop.header {}
  guard let result else { throw FLACError.truncated }
  return result
}
private func getBlock(
  _ path: UnsafePointer<CChar>?, _ out: UnsafeMutablePointer<MetadataPointer?>?,
  _ predicate: (MetadataBlock) -> Bool
) -> Int32 {
  guard let path, let out,
    let header = try? readHeader(URL(fileURLWithPath: String(cString: path))),
    let index = header.blocks.firstIndex(where: predicate),
    let block = try? nativeBlock(header.blocks[index], last: index == header.blocks.count - 1)
  else { return 0 }
  out.pointee = block
  return 1
}
@_cdecl("FLAC__metadata_get_tags")
public func getTags(_ path: UnsafePointer<CChar>?, _ out: UnsafeMutablePointer<MetadataPointer?>?)
  -> Int32
{ getBlock(path, out) { $0.type == 4 } }
@_cdecl("FLAC__metadata_get_cuesheet")
public func getCue(_ path: UnsafePointer<CChar>?, _ out: UnsafeMutablePointer<MetadataPointer?>?)
  -> Int32
{ getBlock(path, out) { $0.type == 5 } }
@_cdecl("FLAC__metadata_get_picture")
public func getPicture(
  _ path: UnsafePointer<CChar>?, _ out: UnsafeMutablePointer<MetadataPointer?>?,
  _ type: FLAC__StreamMetadata_Picture_Type,
  _ mime: UnsafePointer<CChar>?, _ description: UnsafePointer<UInt8>?, _ width: UInt32,
  _ height: UInt32,
  _ depth: UInt32, _ colors: UInt32
) -> Int32 {
  guard let path, let header = try? readHeader(URL(fileURLWithPath: String(cString: path))) else {
    return 0
  }
  let pictures = header.blocks.compactMap { b -> Picture? in
    guard case .picture(let p) = b, type.rawValue == UInt32.max || type.rawValue == p.type,
      mime.map({ String(cString: $0) == p.mimeType }) ?? true,
      description.map({ String(cString: $0) == p.description }) ?? true,
      p.width <= width, p.height <= height, p.depth <= depth, p.colors <= colors
    else { return nil }
    return p
  }
  guard let out,
    let best = pictures.max(by: {
      (UInt64($0.width) * UInt64($0.height), $0.depth) < (
        UInt64($1.width) * UInt64($1.height), $1.depth
      )
    }),
    let p = try? nativeBlock(.picture(best))
  else { return 0 }
  out.pointee = p
  return 1
}
