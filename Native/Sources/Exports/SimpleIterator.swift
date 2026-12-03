import CFLAC
import FLAC
import Foundation

private final class SimpleIterator {
  var url: URL?
  var header: FLACMetadata?
  var index = 0
  var writable = false
  var preserveStats = false
  var status = FLAC__METADATA_SIMPLE_ITERATOR_STATUS_OK
  var blocks: [MetadataBlock] {
    guard let header else { return [] }
    return [.streamInfo(header.streamInfo)] + header.blocks
  }
  func change(_ operation: (inout [MetadataBlock]) throws -> Int) -> Int32 {
    guard writable, let url else {
      status = FLAC__METADATA_SIMPLE_ITERATOR_STATUS_NOT_WRITABLE
      return 0
    }
    do {
      let attributes =
        preserveStats ? try FileManager.default.attributesOfItem(atPath: url.path) : [:]
      var newIndex = index
      try FLACMetadata.edit(input: url) { metadata in
        var all: [MetadataBlock] = [.streamInfo(metadata.streamInfo)] + metadata.blocks
        newIndex = try operation(&all)
        guard case .streamInfo(let info) = all.first else { throw FLACError.invalid("STREAMINFO") }
        metadata.streamInfo = info
        metadata.blocks = Array(all.dropFirst())
      }
      header = try readHeader(url)
      index = newIndex
      if let time = attributes[.modificationDate] {
        try FileManager.default.setAttributes([.modificationDate: time], ofItemAtPath: url.path)
      }
      return 1
    } catch {
      status = FLAC__METADATA_SIMPLE_ITERATOR_STATUS_WRITE_ERROR
      return 0
    }
  }
}
private func simple(_ h: OpaquePointer) -> SimpleIterator {
  Unmanaged<SimpleIterator>.fromOpaque(UnsafeRawPointer(h)).takeUnretainedValue()
}
@_cdecl("FLAC__metadata_simple_iterator_new")
public func simpleNew() -> OpaquePointer {
  OpaquePointer(Unmanaged.passRetained(SimpleIterator()).toOpaque())
}
@_cdecl("FLAC__metadata_simple_iterator_delete")
public func simpleDelete(_ h: OpaquePointer) {
  Unmanaged<SimpleIterator>.fromOpaque(UnsafeRawPointer(h)).release()
}
@_cdecl("FLAC__metadata_simple_iterator_status")
public func simpleStatus(_ h: OpaquePointer) -> FLAC__Metadata_SimpleIteratorStatus {
  let s = simple(h)
  defer { s.status = FLAC__METADATA_SIMPLE_ITERATOR_STATUS_OK }
  return s.status
}
@_cdecl("FLAC__metadata_simple_iterator_init")
public func simpleInit(
  _ h: OpaquePointer, _ path: UnsafePointer<CChar>, _ readOnly: Int32, _ stats: Int32
) -> Int32 {
  let s = simple(h)
  let url = URL(fileURLWithPath: String(cString: path))
  do {
    s.header = try FLACMetadata(Array(Data(contentsOf: url, options: .mappedIfSafe)))
    s.index = 0
    s.url = url
    s.writable = readOnly == 0 && FileManager.default.isWritableFile(atPath: url.path)
    s.preserveStats = stats != 0
    return 1
  } catch {
    s.status =
      FileManager.default.fileExists(atPath: url.path)
      ? FLAC__METADATA_SIMPLE_ITERATOR_STATUS_NOT_A_FLAC_FILE
      : FLAC__METADATA_SIMPLE_ITERATOR_STATUS_ERROR_OPENING_FILE
    return 0
  }
}
@_cdecl("FLAC__metadata_simple_iterator_is_writable")
public func simpleWritable(_ h: OpaquePointer) -> Int32 { simple(h).writable ? 1 : 0 }
@_cdecl("FLAC__metadata_simple_iterator_is_last")
public func simpleLast(_ h: OpaquePointer) -> Int32 {
  let s = simple(h)
  return s.index == s.header?.blocks.count ? 1 : 0
}
@_cdecl("FLAC__metadata_simple_iterator_next")
public func simpleNext(_ h: OpaquePointer) -> Int32 {
  let s = simple(h)
  guard s.index < s.header?.blocks.count ?? 0 else { return 0 }
  s.index += 1
  return 1
}
@_cdecl("FLAC__metadata_simple_iterator_prev")
public func simplePrev(_ h: OpaquePointer) -> Int32 {
  let s = simple(h)
  guard s.index > 0 else { return 0 }
  s.index -= 1
  return 1
}
@_cdecl("FLAC__metadata_simple_iterator_get_block_offset")
public func simpleOffset(_ h: OpaquePointer) -> off_t {
  let s = simple(h)
  return s.blocks.prefix(s.index).reduce(4) { $0 + off_t(4 + ((try? $1.payload().count) ?? 0)) }
}
@_cdecl("FLAC__metadata_simple_iterator_get_block_type")
public func simpleType(_ h: OpaquePointer) -> FLAC__MetadataType {
  let s = simple(h)
  guard s.blocks.indices.contains(s.index) else { return FLAC__METADATA_TYPE_UNDEFINED }
  return FLAC__MetadataType(rawValue: UInt32(s.blocks[s.index].type))
}
@_cdecl("FLAC__metadata_simple_iterator_get_block_length")
public func simpleLength(_ h: OpaquePointer) -> UInt32 {
  let s = simple(h)
  guard s.blocks.indices.contains(s.index) else { return 0 }
  return UInt32((try? s.blocks[s.index].payload().count) ?? 0)
}
@_cdecl("FLAC__metadata_simple_iterator_get_application_id")
public func simpleID(_ h: OpaquePointer, _ out: UnsafeMutablePointer<UInt8>) -> Int32 {
  let s = simple(h)
  guard s.blocks.indices.contains(s.index), case .application(let id, _) = s.blocks[s.index] else {
    s.status = FLAC__METADATA_SIMPLE_ITERATOR_STATUS_ILLEGAL_INPUT
    return 0
  }
  for i in 0..<4 { out[i] = UInt8(truncatingIfNeeded: id >> (24 - i * 8)) }
  return 1
}
@_cdecl("FLAC__metadata_simple_iterator_get_block")
public func simpleBlock(_ h: OpaquePointer) -> MetadataPointer? {
  let s = simple(h)
  guard s.blocks.indices.contains(s.index) else { return nil }
  return try? nativeBlock(s.blocks[s.index], last: simpleLast(h) == 1)
}
private func usePadding(_ blocks: inout [MetadataBlock], next: Int, growth: Int) {
  if growth < -3 {
    blocks.insert(.padding(-growth - 4), at: next)
    return
  }
  guard growth > 0, blocks.indices.contains(next), case .padding(let size) = blocks[next] else {
    return
  }
  if size >= growth {
    blocks[next] = .padding(size - growth)
  } else if size + 4 == growth {
    blocks.remove(at: next)
  }
}
@_cdecl("FLAC__metadata_simple_iterator_set_block")
public func simpleSet(_ h: OpaquePointer, _ block: MetadataPointer, _ pad: Int32) -> Int32 {
  let s = simple(h)
  let idx = s.index
  guard s.writable else {
    s.status = FLAC__METADATA_SIMPLE_ITERATOR_STATUS_NOT_WRITABLE
    return 0
  }
  guard (idx == 0) == (block.pointee.type == FLAC__METADATA_TYPE_STREAMINFO),
    let b = try? swiftBlock(block)
  else {
    s.status = FLAC__METADATA_SIMPLE_ITERATOR_STATUS_ILLEGAL_INPUT
    return 0
  }
  return s.change { all in
    let growth = try b.payload().count - all[idx].payload().count
    all[idx] = b
    if pad != 0 { usePadding(&all, next: idx + 1, growth: growth) }
    return idx
  }
}
@_cdecl("FLAC__metadata_simple_iterator_insert_block_after")
public func simpleInsert(_ h: OpaquePointer, _ block: MetadataPointer, _ pad: Int32) -> Int32 {
  let s = simple(h)
  let idx = s.index + 1
  guard s.writable else {
    s.status = FLAC__METADATA_SIMPLE_ITERATOR_STATUS_NOT_WRITABLE
    return 0
  }
  guard block.pointee.type != FLAC__METADATA_TYPE_STREAMINFO, let b = try? swiftBlock(block) else {
    s.status = FLAC__METADATA_SIMPLE_ITERATOR_STATUS_ILLEGAL_INPUT
    return 0
  }
  return s.change { all in
    if pad != 0 { try usePadding(&all, next: idx, growth: b.payload().count + 4) }
    all.insert(b, at: idx)
    return idx
  }
}
@_cdecl("FLAC__metadata_simple_iterator_delete_block")
public func simpleRemove(_ h: OpaquePointer, _ pad: Int32) -> Int32 {
  let s = simple(h)
  let idx = s.index
  guard s.writable else {
    s.status = FLAC__METADATA_SIMPLE_ITERATOR_STATUS_NOT_WRITABLE
    return 0
  }
  guard idx > 0 else {
    s.status = FLAC__METADATA_SIMPLE_ITERATOR_STATUS_ILLEGAL_INPUT
    return 0
  }
  return s.change { all in
    if pad != 0 { all[idx] = try .padding(all[idx].payload().count) } else { all.remove(at: idx) }
    return idx - 1
  }
}
