import CFLAC
@_spi(Native) import FLAC
import Foundation

private final class Chain {
  var blocks: [MetadataPointer] = []
  var url: URL?
  var headerSize = 0
  var leadingTag: [UInt8] = []
  var status = FLAC__METADATA_CHAIN_STATUS_OK
  var ogg = false
  func clear() {
    blocks.forEach(deleteMetadata)
    blocks.removeAll()
  }
  func updateLast() {
    for (i, b) in blocks.enumerated() { b.pointee.is_last = i == blocks.count - 1 ? 1 : 0 }
  }
  deinit { clear() }

  func load(_ header: FLACMetadata) throws {
    clear()
    for block in [.streamInfo(header.streamInfo)] + header.blocks {
      blocks.append(try nativeBlock(block))
    }
    leadingTag = header.leadingTag
    headerSize = header.audioOffset
    updateLast()
  }
  var size: Int { blocks.reduce(leadingTag.count + 4) { $0 + Int($1.pointee.length) + 4 } }
  func paddingChange(_ use: Bool) -> Int? {
    guard use else { return nil }
    let delta = headerSize - size
    if let last = blocks.last, last.pointee.type == FLAC__METADATA_TYPE_PADDING {
      let n = Int(last.pointee.length) + delta
      if n == -4 || n >= 0 { return n }
    } else if delta >= 4 {
      return delta - 4
    }
    return nil
  }
  func adjust(_ use: Bool) {
    if let n = paddingChange(use) {
      if n == -4 {
        deleteMetadata(blocks.removeLast())
      } else if blocks.last?.pointee.type == FLAC__METADATA_TYPE_PADDING {
        blocks.last?.pointee.length = UInt32(min(n, 0xffffff))
      } else if let padding = newMetadata(FLAC__METADATA_TYPE_PADDING) {
        padding.pointee.length = UInt32(min(n, 0xffffff))
        blocks.append(padding)
      }
    }
    for block in blocks where block.pointee.type == FLAC__METADATA_TYPE_PADDING {
      block.pointee.length = min(block.pointee.length, 0xffffff)
    }
    updateLast()
  }
}
private final class Iterator {
  weak var chain: Chain?
  var index = 0
}
private func value<T: AnyObject>(_ handle: OpaquePointer, _: T.Type) -> T {
  Unmanaged<T>.fromOpaque(UnsafeRawPointer(handle)).takeUnretainedValue()
}
private func chain(_ h: OpaquePointer) -> Chain { value(h, Chain.self) }
private func iterator(_ h: OpaquePointer) -> Iterator { value(h, Iterator.self) }
@_cdecl("FLAC__metadata_chain_new")
public func chainNew() -> OpaquePointer {
  OpaquePointer(Unmanaged.passRetained(Chain()).toOpaque())
}
@_cdecl("FLAC__metadata_chain_delete")
public func chainDelete(_ h: OpaquePointer) {
  Unmanaged<Chain>.fromOpaque(UnsafeRawPointer(h)).release()
}
@_cdecl("FLAC__metadata_chain_status")
public func chainStatus(_ h: OpaquePointer) -> FLAC__Metadata_ChainStatus {
  let c = chain(h)
  defer { c.status = FLAC__METADATA_CHAIN_STATUS_OK }
  return c.status
}
private func load(_ h: OpaquePointer, _ path: UnsafePointer<CChar>, _ ogg: Bool) -> Int32 {
  let c = chain(h)
  let url = URL(fileURLWithPath: String(cString: path))
  do {
    try c.load(FLACMetadata(file: url))
    c.url = url
    c.ogg = ogg
    return 1
  } catch {
    c.status = FLAC__METADATA_CHAIN_STATUS_READ_ERROR
    return 0
  }
}
@_cdecl("FLAC__metadata_chain_read")
public func chainRead(_ h: OpaquePointer, _ path: UnsafePointer<CChar>) -> Int32 {
  load(h, path, false)
}
@_cdecl("FLAC__metadata_chain_read_ogg")
public func chainReadOgg(_ h: OpaquePointer, _ path: UnsafePointer<CChar>) -> Int32 {
  load(h, path, true)
}
@_cdecl("FLAC__metadata_chain_check_if_tempfile_needed")
public func chainTemp(_ h: OpaquePointer, _ use: Int32) -> Int32 {
  let c = chain(h)
  let tailSize = c.paddingChange(use != 0)
  var bytes = c.leadingTag.count + 4
  for block in c.blocks {
    var length = Int(block.pointee.length)
    if block.pointee.type == FLAC__METADATA_TYPE_PADDING {
      if block == c.blocks.last, let tailSize { length = tailSize }
      length = min(0xffffff, length)
    }
    bytes += 4 + length
  }
  if c.blocks.last?.pointee.type != FLAC__METADATA_TYPE_PADDING, let tailSize {
    bytes += 4 + min(0xffffff, tailSize)
  }
  return bytes == c.headerSize ? 0 : 1
}
private func save(_ c: Chain, destination: URL?, padding: Bool, stats: Bool) -> Int32 {
  guard let url = c.url else {
    c.status = FLAC__METADATA_CHAIN_STATUS_READ_WRITE_MISMATCH
    return 0
  }
  guard !c.ogg else {
    c.status = FLAC__METADATA_CHAIN_STATUS_INTERNAL_ERROR
    return 0
  }
  guard let first = c.blocks.first else {
    c.status = FLAC__METADATA_CHAIN_STATUS_ILLEGAL_INPUT
    return 0
  }
  do {
    c.adjust(padding)
    guard case .streamInfo(let info) = try swiftBlock(first) else {
      throw FLACError.invalid("STREAMINFO")
    }
    let blocks = try c.blocks.dropFirst().map { try swiftBlock($0) }
    let attributes = stats ? try FileManager.default.attributesOfItem(atPath: url.path) : [:]
    try FLACMetadata.edit(input: url, output: destination) {
      $0.streamInfo = info
      $0.blocks = blocks
    }
    if let date = attributes[.modificationDate] {
      try FileManager.default.setAttributes(
        [.modificationDate: date], ofItemAtPath: (destination ?? url).path)
    }
    c.headerSize = c.size
    return 1
  } catch {
    c.status = FLAC__METADATA_CHAIN_STATUS_WRITE_ERROR
    return 0
  }
}
@_cdecl("FLAC__metadata_chain_write")
public func chainWrite(_ h: OpaquePointer, _ pad: Int32, _ stats: Int32) -> Int32 {
  save(chain(h), destination: nil, padding: pad != 0, stats: stats != 0)
}
@_cdecl("FLAC__metadata_chain_write_new_file")
public func chainWriteNew(_ h: OpaquePointer, _ path: UnsafePointer<CChar>?, _ pad: Int32) -> Int32
{
  let c = chain(h)
  guard c.url != nil else {
    c.status = FLAC__METADATA_CHAIN_STATUS_READ_WRITE_MISMATCH
    return 0
  }
  guard let path else {
    c.status = FLAC__METADATA_CHAIN_STATUS_ILLEGAL_INPUT
    return 0
  }
  return save(
    c, destination: URL(fileURLWithPath: String(cString: path)), padding: pad != 0, stats: false)
}
@_cdecl("FLAC__metadata_chain_merge_padding")
public func mergePadding(_ h: OpaquePointer) {
  let c = chain(h)
  var result: [MetadataPointer] = []
  for b in c.blocks {
    if let last = result.last, last.pointee.type == FLAC__METADATA_TYPE_PADDING,
      b.pointee.type == last.pointee.type
    {
      last.pointee.length = last.pointee.length &+ 4 &+ b.pointee.length
      deleteMetadata(b)
    } else {
      result.append(b)
    }
  }
  c.blocks = result
  c.updateLast()
}
@_cdecl("FLAC__metadata_chain_sort_padding")
public func sortPadding(_ h: OpaquePointer) {
  let c = chain(h)
  c.blocks =
    c.blocks.filter { $0.pointee.type != FLAC__METADATA_TYPE_PADDING }
    + c.blocks.filter { $0.pointee.type == FLAC__METADATA_TYPE_PADDING }
  mergePadding(h)
}
@_cdecl("FLAC__metadata_iterator_new")
public func iteratorNew() -> OpaquePointer {
  OpaquePointer(Unmanaged.passRetained(Iterator()).toOpaque())
}
@_cdecl("FLAC__metadata_iterator_delete")
public func iteratorDelete(_ h: OpaquePointer) {
  Unmanaged<Iterator>.fromOpaque(UnsafeRawPointer(h)).release()
}
@_cdecl("FLAC__metadata_iterator_init")
public func iteratorInit(_ h: OpaquePointer, _ c: OpaquePointer) {
  let i = iterator(h)
  i.chain = chain(c)
  i.index = 0
}
@_cdecl("FLAC__metadata_iterator_next")
public func iteratorNext(_ h: OpaquePointer) -> Int32 {
  let i = iterator(h)
  guard let c = i.chain, i.index + 1 < c.blocks.count else { return 0 }
  i.index += 1
  return 1
}
@_cdecl("FLAC__metadata_iterator_prev")
public func iteratorPrev(_ h: OpaquePointer) -> Int32 {
  let i = iterator(h)
  guard i.index > 0 else { return 0 }
  i.index -= 1
  return 1
}
@_cdecl("FLAC__metadata_iterator_get_block")
public func iteratorBlock(_ h: OpaquePointer) -> MetadataPointer? {
  let i = iterator(h)
  guard let c = i.chain, c.blocks.indices.contains(i.index) else { return nil }
  return c.blocks[i.index]
}
@_cdecl("FLAC__metadata_iterator_get_block_type")
public func iteratorType(_ h: OpaquePointer) -> FLAC__MetadataType {
  iteratorBlock(h)?.pointee.type ?? FLAC__METADATA_TYPE_UNDEFINED
}
@_cdecl("FLAC__metadata_iterator_set_block")
public func iteratorSet(_ h: OpaquePointer, _ b: MetadataPointer) -> Int32 {
  let i = iterator(h)
  guard let c = i.chain, c.blocks.indices.contains(i.index),
    (i.index == 0) == (b.pointee.type == FLAC__METADATA_TYPE_STREAMINFO)
  else { return 0 }
  if c.blocks[i.index] != b {
    deleteMetadata(c.blocks[i.index])
    c.blocks[i.index] = b
  }
  c.updateLast()
  return 1
}
@_cdecl("FLAC__metadata_iterator_delete_block")
public func iteratorRemove(_ h: OpaquePointer, _ pad: Int32) -> Int32 {
  let i = iterator(h)
  guard i.index > 0, let c = i.chain else { return 0 }
  if pad != 0 {
    guard let p = newMetadata(FLAC__METADATA_TYPE_PADDING) else { return 0 }
    p.pointee.length = c.blocks[i.index].pointee.length
    _ = iteratorSet(h, p)
  } else {
    deleteMetadata(c.blocks.remove(at: i.index))
  }
  i.index -= 1
  c.updateLast()
  return 1
}
private func insert(_ h: OpaquePointer, _ b: MetadataPointer, after: Bool) -> Int32 {
  let i = iterator(h)
  let index = i.index + (after ? 1 : 0)
  guard let c = i.chain, index > 0, index <= c.blocks.count,
    b.pointee.type != FLAC__METADATA_TYPE_STREAMINFO
  else { return 0 }
  c.blocks.insert(b, at: index)
  i.index = index
  c.updateLast()
  return 1
}
@_cdecl("FLAC__metadata_iterator_insert_block_before")
public func iteratorInsertBefore(_ h: OpaquePointer, _ b: MetadataPointer) -> Int32 {
  insert(h, b, after: false)
}
@_cdecl("FLAC__metadata_iterator_insert_block_after")
public func iteratorInsertAfter(_ h: OpaquePointer, _ b: MetadataPointer) -> Int32 {
  insert(h, b, after: true)
}

private func readCallbacks(
  _ h: OpaquePointer, _ io: UnsafeMutableRawPointer?, _ cb: FLAC__IOCallbacks, _ ogg: Bool
) -> Int32 {
  let c = chain(h)
  c.clear()
  c.url = nil
  c.ogg = ogg
  guard let read = cb.read, let seek = cb.seek, cb.tell != nil else {
    c.status = FLAC__METADATA_CHAIN_STATUS_INVALID_CALLBACKS
    return 0
  }
  guard seek(io, 0, SEEK_SET) == 0 else {
    c.status = FLAC__METADATA_CHAIN_STATUS_SEEK_ERROR
    return 0
  }
  enum Stop: Error { case header }
  var header: FLACMetadata?
  let decoder = FLACDecoder(onMetadata: {
    header = $0
    throw Stop.header
  }) { _ in }
  var chunk = [UInt8](repeating: 0, count: 8192)
  var probe: [UInt8] = []
  do {
    while true {
      let n = chunk.withUnsafeMutableBytes { read($0.baseAddress, 1, $0.count, io) }
      guard n > 0, n <= chunk.count else { throw FLACError.truncated }
      if probe.count < 4 {
        probe += chunk.prefix(min(4 - probe.count, n))
        if probe.count == 4 && probe != Array((ogg ? "OggS" : "fLaC").utf8)
          && (ogg || !probe.starts(with: "ID3".utf8))
        {
          c.status = FLAC__METADATA_CHAIN_STATUS_NOT_A_FLAC_FILE
          return 0
        }
      }
      try decoder.feed(Array(chunk.prefix(n)))
    }
  } catch Stop.header {} catch {
    c.status = FLAC__METADATA_CHAIN_STATUS_READ_ERROR
    return 0
  }
  guard let header else { return 0 }
  do {
    try c.load(header)
    return 1
  } catch {
    c.status = FLAC__METADATA_CHAIN_STATUS_BAD_METADATA
    return 0
  }
}
@_cdecl("FLAC__metadata_chain_read_with_callbacks")
public func chainReadCB(_ h: OpaquePointer, _ io: UnsafeMutableRawPointer?, _ cb: FLAC__IOCallbacks)
  -> Int32
{ readCallbacks(h, io, cb, false) }
@_cdecl("FLAC__metadata_chain_read_ogg_with_callbacks")
public func chainReadOggCB(
  _ h: OpaquePointer, _ io: UnsafeMutableRawPointer?, _ cb: FLAC__IOCallbacks
) -> Int32 { readCallbacks(h, io, cb, true) }
private func encodedHeader(_ c: Chain, _ usePadding: Int32) throws -> [UInt8] {
  c.adjust(usePadding != 0)
  var result = c.leadingTag + "fLaC".utf8
  for (i, b) in c.blocks.enumerated() {
    result += try swiftBlock(b).serialized(last: i == c.blocks.count - 1)
  }
  return result
}
private func validCallbackChain(_ c: Chain) -> Bool {
  guard !c.ogg else {
    c.status = FLAC__METADATA_CHAIN_STATUS_INTERNAL_ERROR
    return false
  }
  guard c.url == nil else {
    c.status = FLAC__METADATA_CHAIN_STATUS_READ_WRITE_MISMATCH
    return false
  }
  return true
}
@_cdecl("FLAC__metadata_chain_write_with_callbacks")
public func chainWriteCB(
  _ h: OpaquePointer, _ pad: Int32, _ io: UnsafeMutableRawPointer?, _ cb: FLAC__IOCallbacks
) -> Int32 {
  let c = chain(h)
  guard validCallbackChain(c) else { return 0 }
  guard let write = cb.write, let seek = cb.seek else {
    c.status = FLAC__METADATA_CHAIN_STATUS_INVALID_CALLBACKS
    return 0
  }
  guard chainTemp(h, pad) == 0 else {
    c.status = FLAC__METADATA_CHAIN_STATUS_WRONG_WRITE_CALL
    return 0
  }
  guard seek(io, 0, SEEK_SET) == 0 else {
    c.status = FLAC__METADATA_CHAIN_STATUS_SEEK_ERROR
    return 0
  }
  guard let bytes = try? encodedHeader(c, pad),
    bytes.withUnsafeBytes({ write($0.baseAddress, 1, $0.count, io) }) == bytes.count
  else {
    c.status = FLAC__METADATA_CHAIN_STATUS_WRITE_ERROR
    return 0
  }
  return 1
}
@_cdecl("FLAC__metadata_chain_write_with_callbacks_and_tempfile")
public func chainWriteTempCB(
  _ h: OpaquePointer, _ pad: Int32, _ io: UnsafeMutableRawPointer?, _ cb: FLAC__IOCallbacks,
  _ out: UnsafeMutableRawPointer?, _ dest: FLAC__IOCallbacks
) -> Int32 {
  let c = chain(h)
  guard validCallbackChain(c) else { return 0 }
  guard let read = cb.read, let seek = cb.seek, let eof = cb.eof, let write = dest.write else {
    c.status = FLAC__METADATA_CHAIN_STATUS_INVALID_CALLBACKS
    return 0
  }
  guard seek(io, Int64(c.headerSize), SEEK_SET) == 0 else {
    c.status = FLAC__METADATA_CHAIN_STATUS_SEEK_ERROR
    return 0
  }
  guard let bytes = try? encodedHeader(c, pad),
    bytes.withUnsafeBytes({ write($0.baseAddress, 1, $0.count, out) }) == bytes.count
  else {
    c.status = FLAC__METADATA_CHAIN_STATUS_WRITE_ERROR
    return 0
  }
  var buffer = [UInt8](repeating: 0, count: 8192)
  while eof(io) == 0 {
    let n = buffer.withUnsafeMutableBytes { read($0.baseAddress, 1, $0.count, io) }
    if n == 0 && eof(io) != 0 { break }
    guard n > 0 && n <= buffer.count else {
      c.status = FLAC__METADATA_CHAIN_STATUS_READ_ERROR
      return 0
    }
    guard buffer.withUnsafeBytes({ write($0.baseAddress, 1, n, out) }) == n else {
      c.status = FLAC__METADATA_CHAIN_STATUS_WRITE_ERROR
      return 0
    }
  }
  c.headerSize = bytes.count
  return 1
}
