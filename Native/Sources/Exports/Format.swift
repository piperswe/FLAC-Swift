import CFLAC
import Foundation

@_cdecl("FLAC__format_sample_rate_is_valid")
public func validRate(_ rate: UInt32) -> Int32 { rate <= 1_048_575 ? 1 : 0 }
@_cdecl("FLAC__format_sample_rate_is_subset")
public func subsetRate(_ rate: UInt32) -> Int32 {
  rate < 655360 && (rate < 65536 || rate % 10 == 0) ? 1 : 0
}
@_cdecl("FLAC__format_blocksize_is_subset")
public func subsetBlock(_ size: UInt32, _ rate: UInt32) -> Int32 {
  size <= 16384 && (rate > 48000 || size <= 4608) ? 1 : 0
}
@_cdecl("FLAC__format_vorbiscomment_entry_name_is_legal")
public func legalName(_ name: UnsafePointer<CChar>) -> Int32 {
  UnsafeBufferPointer(start: name, count: strlen(name)).allSatisfy({
    (32...125).contains($0) && $0 != 61
  }) ? 1 : 0
}
@_cdecl("FLAC__format_vorbiscomment_entry_value_is_legal")
public func legalValue(_ v: UnsafePointer<UInt8>?, _ n: UInt32) -> Int32 {
  guard let v else { return n == 0 ? 1 : 0 }
  let count = n == .max ? strlen(UnsafeRawPointer(v).assumingMemoryBound(to: CChar.self)) : Int(n)
  let bytes = UnsafeBufferPointer(start: v, count: count)
  guard let text = String(bytes: bytes, encoding: .utf8) else { return 0 }
  return text.unicodeScalars.allSatisfy { $0.value != 0xfffe && $0.value != 0xffff } ? 1 : 0
}
@_cdecl("FLAC__format_vorbiscomment_entry_is_legal")
public func legalField(_ entry: UnsafePointer<UInt8>?, _ n: UInt32) -> Int32 {
  guard let entry else { return 0 }
  let bytes = UnsafeBufferPointer(start: entry, count: Int(n))
  guard let eq = bytes.firstIndex(of: 61), bytes.prefix(eq).allSatisfy({ (32...125).contains($0) })
  else { return 0 }
  return legalValue(entry + eq + 1, n - UInt32(eq + 1))
}
@_cdecl("FLAC__format_seektable_is_legal")
public func legalTable(_ table: UnsafePointer<FLAC__StreamMetadata_SeekTable>) -> Int32 {
  let t = table.pointee
  guard t.num_points <= 0xffffff / 18 else { return 0 }
  let points = UnsafeBufferPointer(start: t.points, count: Int(t.num_points))
  return zip(points, points.dropFirst()).allSatisfy {
    $1.sample_number == UInt64.max || $0.sample_number < $1.sample_number
  } ? 1 : 0
}
@_cdecl("FLAC__format_seektable_sort")
public func sortTable(_ table: UnsafeMutablePointer<FLAC__StreamMetadata_SeekTable>) -> UInt32 {
  let t = table.pointee
  let points = UnsafeMutableBufferPointer(start: t.points, count: Int(t.num_points))
  var sorted = Array(points).sorted { $0.sample_number < $1.sample_number }
  var previous: UInt64?
  var n = 0
  for point in sorted where point.sample_number != previous || point.sample_number == .max {
    previous = point.sample_number
    sorted[n] = point
    n += 1
  }
  var blank = FLAC__StreamMetadata_SeekPoint()
  blank.sample_number = .max
  for i in points.indices { points[i] = i < n ? sorted[i] : blank }
  return UInt32(n)
}
