import CFLAC
import FLAC
import Foundation

private final class SimpleIterator {
  var url: URL?
  var cursor: FLACMetadataIterator?
  var writable = false
  var preserveStats = false
  var status = FLAC__METADATA_SIMPLE_ITERATOR_STATUS_OK

  func change(_ operation: (FLACMetadataIterator) throws -> Void) -> Int32 {
    guard writable, let url, let cursor else {
      status = FLAC__METADATA_SIMPLE_ITERATOR_STATUS_NOT_WRITABLE
      return 0
    }
    do {
      let attributes =
        preserveStats ? try FileManager.default.attributesOfItem(atPath: url.path) : [:]
      try operation(cursor)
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
    s.cursor = try FLACMetadataIterator(file: url)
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
  simple(h).cursor?.isLast == true ? 1 : 0
}
@_cdecl("FLAC__metadata_simple_iterator_next")
public func simpleNext(_ h: OpaquePointer) -> Int32 {
  simple(h).cursor?.next() == true ? 1 : 0
}
@_cdecl("FLAC__metadata_simple_iterator_prev")
public func simplePrev(_ h: OpaquePointer) -> Int32 {
  simple(h).cursor?.previous() == true ? 1 : 0
}
@_cdecl("FLAC__metadata_simple_iterator_get_block_offset")
public func simpleOffset(_ h: OpaquePointer) -> off_t {
  off_t((try? simple(h).cursor?.blockOffset()) ?? 0)
}
@_cdecl("FLAC__metadata_simple_iterator_get_block_type")
public func simpleType(_ h: OpaquePointer) -> FLAC__MetadataType {
  guard let block = simple(h).cursor?.current else { return FLAC__METADATA_TYPE_UNDEFINED }
  return FLAC__MetadataType(rawValue: UInt32(block.type))
}
@_cdecl("FLAC__metadata_simple_iterator_get_block_length")
public func simpleLength(_ h: OpaquePointer) -> UInt32 {
  UInt32((try? simple(h).cursor?.current.payload().count) ?? 0)
}
@_cdecl("FLAC__metadata_simple_iterator_get_application_id")
public func simpleID(_ h: OpaquePointer, _ out: UnsafeMutablePointer<UInt8>) -> Int32 {
  let s = simple(h)
  guard case .application(let id, _) = s.cursor?.current else {
    s.status = FLAC__METADATA_SIMPLE_ITERATOR_STATUS_ILLEGAL_INPUT
    return 0
  }
  for i in 0..<4 { out[i] = UInt8(truncatingIfNeeded: id >> (24 - i * 8)) }
  return 1
}
@_cdecl("FLAC__metadata_simple_iterator_get_block")
public func simpleBlock(_ h: OpaquePointer) -> MetadataPointer? {
  guard let cursor = simple(h).cursor else { return nil }
  return try? nativeBlock(cursor.current, last: cursor.isLast)
}
@_cdecl("FLAC__metadata_simple_iterator_set_block")
public func simpleSet(_ h: OpaquePointer, _ block: MetadataPointer, _ pad: Int32) -> Int32 {
  let s = simple(h)
  guard s.writable else {
    s.status = FLAC__METADATA_SIMPLE_ITERATOR_STATUS_NOT_WRITABLE
    return 0
  }
  guard (s.cursor?.index == 0) == (block.pointee.type == FLAC__METADATA_TYPE_STREAMINFO),
    let b = try? swiftBlock(block)
  else {
    s.status = FLAC__METADATA_SIMPLE_ITERATOR_STATUS_ILLEGAL_INPUT
    return 0
  }
  return s.change { try $0.replace(with: b, usePadding: pad != 0) }
}
@_cdecl("FLAC__metadata_simple_iterator_insert_block_after")
public func simpleInsert(_ h: OpaquePointer, _ block: MetadataPointer, _ pad: Int32) -> Int32 {
  let s = simple(h)
  guard s.writable else {
    s.status = FLAC__METADATA_SIMPLE_ITERATOR_STATUS_NOT_WRITABLE
    return 0
  }
  guard block.pointee.type != FLAC__METADATA_TYPE_STREAMINFO, let b = try? swiftBlock(block) else {
    s.status = FLAC__METADATA_SIMPLE_ITERATOR_STATUS_ILLEGAL_INPUT
    return 0
  }
  return s.change { try $0.insertAfter(b, usePadding: pad != 0) }
}
@_cdecl("FLAC__metadata_simple_iterator_delete_block")
public func simpleRemove(_ h: OpaquePointer, _ pad: Int32) -> Int32 {
  let s = simple(h)
  guard s.writable else {
    s.status = FLAC__METADATA_SIMPLE_ITERATOR_STATUS_NOT_WRITABLE
    return 0
  }
  guard let cursor = s.cursor, cursor.index > 0 else {
    s.status = FLAC__METADATA_SIMPLE_ITERATOR_STATUS_ILLEGAL_INPUT
    return 0
  }
  return s.change { try $0.remove(replaceWithPadding: pad != 0) }
}
