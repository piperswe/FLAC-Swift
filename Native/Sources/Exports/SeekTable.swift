import CFLAC
import Foundation

public typealias NativePoint = FLAC__StreamMetadata_SeekPoint

@_cdecl("FLAC__metadata_object_seektable_resize_points")
public func resizePoints(_ object: MetadataPointer, _ newCount: UInt32) -> Int32 {
  guard object.pointee.type == FLAC__METADATA_TYPE_SEEKTABLE, newCount <= 0xffffff / 18 else {
    return 0
  }
  var t = object.pointee.data.seek_table
  if newCount == 0 {
    free(t.points)
    t.points = nil
  } else {
    guard let raw = realloc(t.points, Int(newCount) * MemoryLayout<NativePoint>.stride) else {
      return 0
    }
    t.points = raw.assumingMemoryBound(to: NativePoint.self)
    if newCount > t.num_points {
      var blank = NativePoint()
      blank.sample_number = .max
      for i in Int(t.num_points)..<Int(newCount) { t.points[i] = blank }
    }
  }
  t.num_points = newCount
  object.pointee.data.seek_table = t
  object.pointee.length = newCount * 18
  return 1
}
@_cdecl("FLAC__metadata_object_seektable_set_point")
public func setPoint(_ p: MetadataPointer, _ i: UInt32, _ point: NativePoint) {
  if i < p.pointee.data.seek_table.num_points { p.pointee.data.seek_table.points[Int(i)] = point }
}
@_cdecl("FLAC__metadata_object_seektable_insert_point")
public func insertPoint(_ p: MetadataPointer, _ i: UInt32, _ point: NativePoint) -> Int32 {
  let n = p.pointee.data.seek_table.num_points
  guard i <= n, n < UInt32.max, resizePoints(p, n + 1) == 1 else { return 0 }
  let data = p.pointee.data.seek_table.points!
  memmove(data + Int(i) + 1, data + Int(i), Int(n - i) * MemoryLayout<NativePoint>.stride)
  data[Int(i)] = point
  return 1
}
@_cdecl("FLAC__metadata_object_seektable_delete_point")
public func deletePoint(_ p: MetadataPointer, _ i: UInt32) -> Int32 {
  let t = p.pointee.data.seek_table
  guard i < t.num_points else { return 0 }
  memmove(
    t.points + Int(i), t.points + Int(i) + 1,
    Int(t.num_points - i - 1) * MemoryLayout<NativePoint>.stride)
  return resizePoints(p, t.num_points - 1)
}
@_cdecl("FLAC__metadata_object_seektable_is_legal")
public func legalPoints(_ p: MetadataPointer) -> Int32 { legalTable(&p.pointee.data.seek_table) }
@_cdecl("FLAC__metadata_object_seektable_template_append_placeholders")
public func addPlaceholders(_ p: MetadataPointer, _ count: UInt32) -> Int32 {
  guard count <= UInt32.max - p.pointee.data.seek_table.num_points else { return 0 }
  return resizePoints(p, p.pointee.data.seek_table.num_points + count)
}
@_cdecl("FLAC__metadata_object_seektable_template_append_point")
public func addPoint(_ p: MetadataPointer, _ sample: UInt64) -> Int32 {
  var point = NativePoint()
  point.sample_number = sample
  return insertPoint(p, p.pointee.data.seek_table.num_points, point)
}
@_cdecl("FLAC__metadata_object_seektable_template_append_points")
public func addPoints(_ p: MetadataPointer, _ samples: UnsafePointer<UInt64>?, _ count: UInt32)
  -> Int32
{
  let start = Int(p.pointee.data.seek_table.num_points)
  guard count == 0 || samples != nil, addPlaceholders(p, count) == 1 else { return 0 }
  for i in 0..<Int(count) {
    p.pointee.data.seek_table.points[start + i].sample_number = samples![i]
  }
  return 1
}
@_cdecl("FLAC__metadata_object_seektable_template_append_spaced_points")
public func spacedPoints(_ p: MetadataPointer, _ n: UInt32, _ total: UInt64) -> Int32 {
  guard n > 0 && total > 0 else { return 1 }
  guard n <= 0xffffff / 18 else { return 0 }
  let points = (0..<UInt64(n)).map {
    total < UInt64.max / UInt64(n) ? total * $0 / UInt64(n) : total / UInt64(n) * $0
  }
  return points.withUnsafeBufferPointer { addPoints(p, $0.baseAddress, n) }
}
@_cdecl("FLAC__metadata_object_seektable_template_append_spaced_points_by_samples")
public func intervalPoints(_ p: MetadataPointer, _ step: UInt32, _ total: UInt64) -> Int32 {
  guard step > 0, total > 0 else { return 1 }
  let required = (total - 1) / UInt64(step) + 1
  let n = min(required, 32768)
  let interval = required > n ? total / n : UInt64(step)
  let points = (0..<n).map { $0 * interval }
  return points.withUnsafeBufferPointer { addPoints(p, $0.baseAddress, UInt32(n)) }
}
@_cdecl("FLAC__metadata_object_seektable_template_sort")
public func templateSort(_ p: MetadataPointer, _ compact: Int32) -> Int32 {
  let n = sortTable(&p.pointee.data.seek_table)
  return compact == 0 ? 1 : resizePoints(p, n)
}
