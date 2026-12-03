import CFLAC
import Foundation

public typealias CommentEntry = FLAC__StreamMetadata_VorbisComment_Entry
private func content(_ entry: CommentEntry) -> [UInt8] {
  Array(UnsafeBufferPointer(start: entry.entry, count: Int(entry.length)))
}
private func entryCopy(_ entry: CommentEntry, _ copy: Int32) -> CommentEntry? {
  if copy == 0 { return entry }
  guard let p = cBytes(content(entry)) else { return nil }
  return CommentEntry(length: entry.length, entry: p)
}
@_cdecl("FLAC__metadata_object_vorbiscomment_set_vendor_string")
public func setVendor(_ p: MetadataPointer, _ text: CommentEntry, _ copy: Int32) -> Int32 {
  var vc = p.pointee.data.vorbis_comment
  guard legalValue(text.entry, text.length) == 1, let replacement = entryCopy(text, copy),
    UInt64(p.pointee.length - vc.vendor_string.length) + UInt64(text.length) <= UInt32.max
  else { return 0 }
  p.pointee.length = p.pointee.length - vc.vendor_string.length + text.length
  free(vc.vendor_string.entry)
  vc.vendor_string = replacement
  p.pointee.data.vorbis_comment = vc
  return 1
}
@_cdecl("FLAC__metadata_object_vorbiscomment_resize_comments")
public func resizeComments(_ p: MetadataPointer, _ count: UInt32) -> Int32 {
  var vc = p.pointee.data.vorbis_comment
  let n = vc.num_comments
  if count == n { return 1 }
  guard count <= 0xffffff / 4 else { return 0 }
  if count < n {
    for i in Int(count)..<Int(n) {
      let e = vc.comments[i]
      p.pointee.length -= e.length + 4
      free(e.entry)
    }
    if count == 0 {
      free(vc.comments)
      vc.comments = nil
    }
  } else {
    guard let raw = realloc(vc.comments, Int(count) * MemoryLayout<CommentEntry>.stride) else {
      return 0
    }
    vc.comments = raw.assumingMemoryBound(to: CommentEntry.self)
    for i in Int(n)..<Int(count) {
      guard let empty = cBytes([]) else {
        for added in Int(n)..<i { free(vc.comments[added].entry) }
        p.pointee.data.vorbis_comment = vc
        return 0
      }
      vc.comments[i] = CommentEntry(length: 0, entry: empty)
    }
    p.pointee.length += 4 * (count - n)
  }
  vc.num_comments = count
  p.pointee.data.vorbis_comment = vc
  return 1
}
@_cdecl("FLAC__metadata_object_vorbiscomment_set_comment")
public func setComment(_ p: MetadataPointer, _ i: UInt32, _ entry: CommentEntry, _ copy: Int32)
  -> Int32
{
  let vc = p.pointee.data.vorbis_comment
  guard i < vc.num_comments, legalField(entry.entry, entry.length) == 1,
    let new = entryCopy(entry, copy)
  else { return 0 }
  let old = vc.comments[Int(i)]
  p.pointee.length = p.pointee.length - old.length + new.length
  vc.comments[Int(i)] = new
  free(old.entry)
  return 1
}
@_cdecl("FLAC__metadata_object_vorbiscomment_insert_comment")
public func insertComment(_ p: MetadataPointer, _ i: UInt32, _ entry: CommentEntry, _ copy: Int32)
  -> Int32
{
  let n = p.pointee.data.vorbis_comment.num_comments
  guard i <= n, n < UInt32.max, legalField(entry.entry, entry.length) == 1,
    let new = entryCopy(entry, copy)
  else { return 0 }
  guard resizeComments(p, n + 1) == 1 else {
    if copy != 0 { free(new.entry) }
    return 0
  }
  let entries = p.pointee.data.vorbis_comment.comments!
  free(entries[Int(n)].entry)
  memmove(entries + Int(i) + 1, entries + Int(i), Int(n - i) * MemoryLayout<CommentEntry>.stride)
  entries[Int(i)] = new
  p.pointee.length += new.length
  return 1
}
@_cdecl("FLAC__metadata_object_vorbiscomment_delete_comment")
public func deleteComment(_ p: MetadataPointer, _ i: UInt32) -> Int32 {
  var vc = p.pointee.data.vorbis_comment
  guard i < vc.num_comments else { return 0 }
  let old = vc.comments[Int(i)]
  memmove(
    vc.comments + Int(i), vc.comments + Int(i) + 1,
    Int(vc.num_comments - i - 1) * MemoryLayout<CommentEntry>.stride)
  free(old.entry)
  vc.num_comments -= 1
  p.pointee.length -= old.length + 4
  if vc.num_comments == 0 {
    free(vc.comments)
    vc.comments = nil
  }
  p.pointee.data.vorbis_comment = vc
  return 1
}
@_cdecl("FLAC__metadata_object_vorbiscomment_entry_to_name_value_pair")
public func splitEntry(
  _ entry: CommentEntry, _ key: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>,
  _ value: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>
) -> Int32 {
  let bytes = content(entry)
  guard let i = bytes.firstIndex(of: 61), let name = cBytes(Array(bytes[..<i])) else { return 0 }
  guard let text = cBytes(Array(bytes[(i + 1)...])) else {
    free(name)
    return 0
  }
  key.pointee = UnsafeMutableRawPointer(name).assumingMemoryBound(to: CChar.self)
  value.pointee = UnsafeMutableRawPointer(text).assumingMemoryBound(to: CChar.self)
  return 1
}
@_cdecl("FLAC__metadata_object_vorbiscomment_entry_matches")
public func entryMatches(_ entry: CommentEntry, _ key: UnsafePointer<CChar>, _ length: UInt32)
  -> Int32
{
  guard length < entry.length, let bytes = entry.entry, bytes[Int(length)] == 61 else { return 0 }
  return strncasecmp(UnsafeRawPointer(bytes).assumingMemoryBound(to: CChar.self), key, Int(length))
    == 0 ? 1 : 0
}
@_cdecl("FLAC__metadata_object_vorbiscomment_find_entry_from")
public func findEntry(
  _ p: UnsafePointer<FLAC__StreamMetadata>, _ start: UInt32, _ key: UnsafePointer<CChar>
) -> Int32 {
  let vc = p.pointee.data.vorbis_comment
  guard start < vc.num_comments else { return -1 }
  let length = UInt32(strlen(key))
  for i in Int(start)..<Int(vc.num_comments) where entryMatches(vc.comments[i], key, length) == 1 {
    return Int32(i)
  }
  return -1
}
@_cdecl("FLAC__metadata_object_vorbiscomment_remove_entry_matching")
public func removeEntry(_ p: MetadataPointer, _ key: UnsafePointer<CChar>) -> Int32 {
  let i = findEntry(p, 0, key)
  return i < 0 ? 0 : deleteComment(p, UInt32(i))
}
@_cdecl("FLAC__metadata_object_vorbiscomment_remove_entries_matching")
public func removeEntries(_ p: MetadataPointer, _ key: UnsafePointer<CChar>) -> Int32 {
  var n: Int32 = 0
  while removeEntry(p, key) == 1 { n += 1 }
  return n
}
@_cdecl("FLAC__metadata_object_vorbiscomment_replace_comment")
public func replaceComment(_ p: MetadataPointer, _ entry: CommentEntry, _ all: Int32, _ copy: Int32)
  -> Int32
{
  let bytes = content(entry)
  guard legalField(entry.entry, entry.length) == 1, let eq = bytes.firstIndex(of: 61) else {
    return 0
  }
  return String(decoding: bytes[..<eq], as: UTF8.self).withCString { key in
    let i = findEntry(p, 0, key)
    guard i >= 0 else { return appendComment(p, entry, copy) }
    guard setComment(p, UInt32(i), entry, copy) == 1 else { return 0 }
    if all != 0 {
      while true {
        let next = findEntry(p, UInt32(i + 1), key)
        if next < 0 { break }
        _ = deleteComment(p, UInt32(next))
      }
    }
    return 1
  }
}
