import CFLAC
import Foundation

@_cdecl("FLAC__metadata_object_application_set_data")
public func appData(
  _ p: MetadataPointer, _ bytes: UnsafeMutablePointer<UInt8>?, _ n: UInt32, _ copy: Int32
) -> Int32 {
  guard n <= 0xfffffb, bytes != nil || n == 0 else { return 0 }
  let data = copy == 0 ? bytes : cBytes(Array(UnsafeBufferPointer(start: bytes, count: Int(n))))
  if n > 0 && data == nil { return 0 }
  free(p.pointee.data.application.data)
  p.pointee.data.application.data = data
  p.pointee.length = n + 4
  return 1
}
@_cdecl("FLAC__metadata_object_picture_set_data")
public func picData(
  _ p: MetadataPointer, _ bytes: UnsafeMutablePointer<UInt8>?, _ n: UInt32, _ copy: Int32
) -> Int32 {
  var pic = p.pointee.data.picture
  guard bytes != nil || n == 0, UInt64(p.pointee.length - pic.data_length) + UInt64(n) <= 0xffffff
  else { return 0 }
  let data = copy == 0 ? bytes : cBytes(Array(UnsafeBufferPointer(start: bytes, count: Int(n))))
  if n > 0 && data == nil { return 0 }
  p.pointee.length = p.pointee.length - pic.data_length + n
  free(pic.data)
  pic.data = data
  pic.data_length = n
  p.pointee.data.picture = pic
  return 1
}
@_cdecl("FLAC__metadata_object_picture_set_mime_type")
public func picMime(_ p: MetadataPointer, _ text: UnsafeMutablePointer<CChar>, _ copy: Int32)
  -> Int32
{
  guard let new = copy == 0 ? text : strdup(text) else { return 0 }
  let old = p.pointee.data.picture.mime_type!
  p.pointee.length = p.pointee.length - UInt32(strlen(old)) + UInt32(strlen(new))
  free(old)
  p.pointee.data.picture.mime_type = new
  return 1
}
@_cdecl("FLAC__metadata_object_picture_set_description")
public func picDescription(_ p: MetadataPointer, _ text: UnsafeMutablePointer<UInt8>, _ copy: Int32)
  -> Int32
{
  let src = UnsafeMutableRawPointer(text).assumingMemoryBound(to: CChar.self)
  guard let new = copy == 0 ? src : strdup(src) else { return 0 }
  let old = UnsafeMutableRawPointer(p.pointee.data.picture.description!).assumingMemoryBound(
    to: CChar.self)
  p.pointee.length = p.pointee.length - UInt32(strlen(old)) + UInt32(strlen(new))
  free(old)
  p.pointee.data.picture.description = UnsafeMutableRawPointer(new).assumingMemoryBound(
    to: UInt8.self)
  return 1
}

func violation(_ reason: StaticString, _ out: UnsafeMutablePointer<UnsafePointer<CChar>?>?) -> Int32
{
  out?.pointee = UnsafeRawPointer(reason.utf8Start).assumingMemoryBound(to: CChar.self)
  return 0
}
@_cdecl("FLAC__format_picture_is_legal")
public func legalPicture(
  _ picture: UnsafePointer<FLAC__StreamMetadata_Picture>,
  _ reason: UnsafeMutablePointer<UnsafePointer<CChar>?>?
) -> Int32 {
  let p = picture.pointee
  guard let mime = p.mime_type,
    UnsafeBufferPointer(start: mime, count: strlen(mime)).allSatisfy({ (32...126).contains($0) })
  else {
    return violation(
      "MIME type string must contain only printable ASCII characters (0x20-0x7e)", reason)
  }
  guard legalValue(p.description, .max) == 1 else {
    return violation("description string must be valid UTF-8", reason)
  }
  return 1
}
@_cdecl("FLAC__metadata_object_picture_is_legal")
public func picLegal(_ p: MetadataPointer, _ reason: UnsafeMutablePointer<UnsafePointer<CChar>?>?)
  -> Int32
{ legalPicture(&p.pointee.data.picture, reason) }
