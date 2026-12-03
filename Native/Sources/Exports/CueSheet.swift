import CFLAC
// Derived from the FLAC 1.5.0 cuesheet object and format APIs. See COPYING.Xiph.
import Foundation

public typealias CueTrack = FLAC__StreamMetadata_CueSheet_Track
public typealias CueIndex = FLAC__StreamMetadata_CueSheet_Index
private func storage<T>(_ values: [T]) -> UnsafeMutablePointer<T>? {
  guard !values.isEmpty, let raw = malloc(values.count * MemoryLayout<T>.stride) else { return nil }
  let destination = raw.assumingMemoryBound(to: T.self)
  values.withUnsafeBufferPointer { destination.initialize(from: $0.baseAddress!, count: $0.count) }
  return destination
}
private func duplicate(_ track: CueTrack) -> CueTrack? {
  var result = track
  result.indices = storage(
    Array(UnsafeBufferPointer(start: track.indices, count: Int(track.num_indices))))
  return result.indices != nil || track.num_indices == 0 ? result : nil
}
@_cdecl("FLAC__metadata_object_cuesheet_track_new")
public func newTrack() -> UnsafeMutablePointer<CueTrack>? { storage([CueTrack()]) }
@_cdecl("FLAC__metadata_object_cuesheet_track_clone")
public func cloneTrack(_ src: UnsafePointer<CueTrack>) -> UnsafeMutablePointer<CueTrack>? {
  guard let copy = duplicate(src.pointee) else { return nil }
  guard let track = storage([copy]) else {
    free(copy.indices)
    return nil
  }
  return track
}
@_cdecl("FLAC__metadata_object_cuesheet_track_delete")
public func deleteTrack(_ p: UnsafeMutablePointer<CueTrack>?) {
  if let p {
    free(p.pointee.indices)
    free(p)
  }
}

private func changeIndices(_ p: MetadataPointer, _ t: UInt32, _ change: (inout [CueIndex]) -> Bool)
  -> Int32
{
  let c = p.pointee.data.cue_sheet
  guard t < c.num_tracks else { return 0 }
  let track = c.tracks.advanced(by: Int(t))
  let old = Int(track.pointee.num_indices)
  var indices = Array(UnsafeBufferPointer(start: track.pointee.indices, count: old))
  guard change(&indices), indices.count <= 255 else { return 0 }
  let data = storage(indices)
  guard data != nil || indices.isEmpty else { return 0 }
  free(track.pointee.indices)
  track.pointee.indices = data
  track.pointee.num_indices = UInt8(indices.count)
  p.pointee.length = UInt32(Int(p.pointee.length) + 12 * (indices.count - old))
  return 1
}
@_cdecl("FLAC__metadata_object_cuesheet_track_resize_indices")
public func resizeIndices(_ p: MetadataPointer, _ t: UInt32, _ n: UInt32) -> Int32 {
  guard n <= 255 else { return 0 }
  return changeIndices(p, t) { values in
    values =
      Array(values.prefix(Int(n)))
      + Array(repeating: CueIndex(), count: max(0, Int(n) - values.count))
    return true
  }
}
@_cdecl("FLAC__metadata_object_cuesheet_track_insert_index")
public func insertIndex(_ p: MetadataPointer, _ t: UInt32, _ i: UInt32, _ entry: CueIndex) -> Int32
{
  changeIndices(p, t) {
    guard i <= $0.count else { return false }
    $0.insert(entry, at: Int(i))
    return true
  }
}
@_cdecl("FLAC__metadata_object_cuesheet_track_insert_blank_index")
public func blankIndex(_ p: MetadataPointer, _ t: UInt32, _ i: UInt32) -> Int32 {
  insertIndex(p, t, i, CueIndex())
}
@_cdecl("FLAC__metadata_object_cuesheet_track_delete_index")
public func removeIndex(_ p: MetadataPointer, _ t: UInt32, _ i: UInt32) -> Int32 {
  changeIndices(p, t) {
    guard i < $0.count else { return false }
    $0.remove(at: Int(i))
    return true
  }
}
private func tracks(_ p: MetadataPointer) -> [CueTrack] {
  let c = p.pointee.data.cue_sheet
  return Array(UnsafeBufferPointer(start: c.tracks, count: Int(c.num_tracks)))
}
private func replaceTracks(_ p: MetadataPointer, _ values: [CueTrack]) -> Bool {
  guard values.count <= 255 else { return false }
  let data = storage(values)
  guard values.isEmpty || data != nil else { return false }
  free(p.pointee.data.cue_sheet.tracks)
  p.pointee.data.cue_sheet.tracks = data
  p.pointee.data.cue_sheet.num_tracks = UInt32(values.count)
  p.pointee.length = values.reduce(396) { $0 + 36 + 12 * UInt32($1.num_indices) }
  return true
}
@_cdecl("FLAC__metadata_object_cuesheet_resize_tracks")
public func resizeTracks(_ p: MetadataPointer, _ n: UInt32) -> Int32 {
  guard n <= 255 else { return 0 }
  let old = tracks(p)
  guard
    replaceTracks(
      p, Array(old.prefix(Int(n))) + Array(repeating: CueTrack(), count: max(0, Int(n) - old.count))
    )
  else { return 0 }
  old.dropFirst(Int(n)).forEach { free($0.indices) }
  return 1
}
private func putTrack(
  _ p: MetadataPointer, _ i: UInt32, _ src: CueTrack, _ copy: Int32, _ insert: Bool
) -> Int32 {
  var a = tracks(p)
  guard i < a.count || (insert && i == a.count) else { return 0 }
  guard let track = copy != 0 ? duplicate(src) : src else { return 0 }
  let old = insert ? nil : a[Int(i)].indices
  if insert { a.insert(track, at: Int(i)) } else { a[Int(i)] = track }
  guard replaceTracks(p, a) else {
    if copy != 0 { free(track.indices) }
    return 0
  }
  if old != track.indices { free(old) }
  return 1
}
@_cdecl("FLAC__metadata_object_cuesheet_set_track")
public func setTrack(_ p: MetadataPointer, _ i: UInt32, _ t: UnsafePointer<CueTrack>, _ copy: Int32)
  -> Int32
{ putTrack(p, i, t.pointee, copy, false) }
@_cdecl("FLAC__metadata_object_cuesheet_insert_track")
public func insertTrack(
  _ p: MetadataPointer, _ i: UInt32, _ t: UnsafePointer<CueTrack>, _ copy: Int32
) -> Int32 { putTrack(p, i, t.pointee, copy, true) }
@_cdecl("FLAC__metadata_object_cuesheet_insert_blank_track")
public func blankTrack(_ p: MetadataPointer, _ i: UInt32) -> Int32 {
  putTrack(p, i, CueTrack(), 0, true)
}
@_cdecl("FLAC__metadata_object_cuesheet_delete_track")
public func removeTrack(_ p: MetadataPointer, _ i: UInt32) -> Int32 {
  var a = tracks(p)
  guard i < a.count else { return 0 }
  let removed = a.remove(at: Int(i))
  guard replaceTracks(p, a) else { return 0 }
  free(removed.indices)
  return 1
}
@_cdecl("FLAC__format_cuesheet_is_legal")
public func legalCue(
  _ ptr: UnsafePointer<FLAC__StreamMetadata_CueSheet>, _ cd: Int32,
  _ reason: UnsafeMutablePointer<UnsafePointer<CChar>?>?
) -> Int32 {
  let c = ptr.pointee
  if cd != 0 && c.lead_in < 88200 {
    return violation("CD-DA cue sheet must have a lead-in length of at least 2 seconds", reason)
  }
  if cd != 0 && c.lead_in % 588 != 0 {
    return violation(
      "CD-DA cue sheet lead-in length must be evenly divisible by 588 samples", reason)
  }
  guard c.num_tracks > 0 else {
    return violation("cue sheet must have at least one track (the lead-out)", reason)
  }
  let last = Int(c.num_tracks) - 1
  if cd != 0 && c.tracks[last].number != 170 {
    return violation("CD-DA cue sheet must have a lead-out track number 170 (0xAA)", reason)
  }
  for i in 0...last {
    let t = c.tracks[i]
    if t.number == 0 { return violation("cue sheet may not have a track number 0", reason) }
    if cd != 0 {
      if t.number > 99 && t.number != 170 {
        return violation("CD-DA cue sheet track number must be 1-99 or 170", reason)
      }
      if t.offset % 588 != 0 {
        return violation(
          i == last
            ? "CD-DA cue sheet lead-out offset must be evenly divisible by 588 samples"
            : "CD-DA cue sheet track offset must be evenly divisible by 588 samples", reason)
      }
    }
    if i < last {
      guard t.num_indices > 0 else {
        return violation("cue sheet track must have at least one index point", reason)
      }
      guard t.indices[0].number <= 1 else {
        return violation("cue sheet track's first index number must be 0 or 1", reason)
      }
    }
    for j in 0..<Int(t.num_indices) {
      if cd != 0 && t.indices[j].offset % 588 != 0 {
        return violation(
          "CD-DA cue sheet track index offset must be evenly divisible by 588 samples", reason)
      }
      if j > 0 && Int(t.indices[j].number) != Int(t.indices[j - 1].number) + 1 {
        return violation("cue sheet track index numbers must increase by 1", reason)
      }
    }
  }
  return 1
}
@_cdecl("FLAC__metadata_object_cuesheet_is_legal")
public func cueLegal(
  _ p: MetadataPointer, _ cd: Int32, _ reason: UnsafeMutablePointer<UnsafePointer<CChar>?>?
) -> Int32 { legalCue(&p.pointee.data.cue_sheet, cd, reason) }
@_cdecl("FLAC__metadata_object_cuesheet_calculate_cddb_id")
public func discID(_ p: MetadataPointer) -> UInt32 {
  let a = tracks(p)
  let lead = p.pointee.data.cue_sheet.lead_in
  guard a.count >= 2 else { return 0 }
  func seconds(_ t: CueTrack) -> UInt32 {
    for j in 0..<min(Int(t.num_indices), 2) where t.indices[j].number == 1 {
      return UInt32(truncatingIfNeeded: (lead &+ t.offset &+ t.indices[j].offset) / 44100)
    }
    return 0
  }
  let duration = UInt32(truncatingIfNeeded: (lead &+ a.last!.offset) / 44100) &- seconds(a[0])
  var sum: UInt32 = 0
  for track in a.dropLast() {
    var n = seconds(track)
    while n > 0 {
      sum += n % 10
      n /= 10
    }
  }
  return (sum % 255) << 24 | duration << 8 | UInt32(a.count - 1)
}
