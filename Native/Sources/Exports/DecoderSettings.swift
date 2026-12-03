import CFLAC
import FLAC
import Foundation

@_cdecl("FLAC__stream_decoder_get_state")
public func decoderGetState(_ p: ConstDecoder) -> FLAC__StreamDecoderState { decoderState(p).state }

@_cdecl("FLAC__stream_decoder_get_resolved_state_string")
public func decoderResolvedState(_ p: ConstDecoder) -> UnsafePointer<CChar>? {
  flacSwiftDecoderStateString(decoderGetState(p))
}

@_cdecl("FLAC__stream_decoder_get_total_samples")
public func decoderGetTotalSamples(_ p: ConstDecoder) -> UInt64 { decoderState(p).total }

@_cdecl("FLAC__stream_decoder_get_md5_checking")
public func decoderGetMd5Checking(_ p: ConstDecoder) -> Int32 { decoderState(p).md5 ? 1 : 0 }

@_cdecl("FLAC__stream_decoder_get_decode_chained_stream")
public func decoderGetDecodeChainedStream(_ p: ConstDecoder) -> Int32 {
  decoderState(p).chained ? 1 : 0
}

@_cdecl("FLAC__stream_decoder_get_channels")
public func decoderGetChannels(_ p: ConstDecoder) -> UInt32 {
  UInt32(decoderState(p).format?.channels ?? 0)
}

@_cdecl("FLAC__stream_decoder_get_sample_rate")
public func decoderGetSampleRate(_ p: ConstDecoder) -> UInt32 {
  UInt32(decoderState(p).format?.sampleRate ?? 0)
}

@_cdecl("FLAC__stream_decoder_get_bits_per_sample")
public func decoderGetBitsPerSample(_ p: ConstDecoder) -> UInt32 {
  UInt32(decoderState(p).format?.bitsPerSample ?? 0)
}

@_cdecl("FLAC__stream_decoder_get_blocksize")
public func decoderGetBlocksize(_ p: ConstDecoder) -> UInt32 { decoderState(p).blocksize }

@_cdecl("FLAC__stream_decoder_get_channel_assignment")
public func decoderGetChannelAssignment(_ p: ConstDecoder) -> FLAC__ChannelAssignment {
  decoderState(p).assignment
}

@_cdecl("FLAC__stream_decoder_set_md5_checking")
public func decoderSetMd5Checking(_ p: DecoderPointer, _ value: Int32) -> Int32 {
  let s = decoderState(p)
  guard s.stream == nil else { return 0 }
  s.md5 = value != 0
  return 1
}

@_cdecl("FLAC__stream_decoder_set_decode_chained_stream")
public func decoderSetDecodeChainedStream(_ p: DecoderPointer, _ value: Int32) -> Int32 {
  let s = decoderState(p)
  guard s.stream == nil else { return 0 }
  s.chained = value != 0
  return 1
}

@_cdecl("FLAC__stream_decoder_set_metadata_respond")
public func decoderSetMetadataRespond(_ p: DecoderPointer, _ type: FLAC__MetadataType) -> Int32 {
  let s = decoderState(p)
  guard s.stream == nil else { return 0 }
  s.filter.insert(type.rawValue)
  return 1
}

@_cdecl("FLAC__stream_decoder_set_metadata_ignore")
public func decoderSetMetadataIgnore(_ p: DecoderPointer, _ type: FLAC__MetadataType) -> Int32 {
  let s = decoderState(p)
  guard s.stream == nil else { return 0 }
  s.filter.remove(type.rawValue)
  return 1
}

@_cdecl("FLAC__stream_decoder_set_metadata_respond_all")
public func decoderSetMetadataRespondAll(_ p: DecoderPointer) -> Int32 {
  let s = decoderState(p)
  guard s.stream == nil else { return 0 }
  s.filter = Set(0..<127)
  s.applicationFilter.removeAll()
  return 1
}

@_cdecl("FLAC__stream_decoder_set_metadata_ignore_all")
public func decoderSetMetadataIgnoreAll(_ p: DecoderPointer) -> Int32 {
  let s = decoderState(p)
  guard s.stream == nil else { return 0 }
  s.filter = []
  s.applicationFilter.removeAll()
  return 1
}

@_cdecl("FLAC__stream_decoder_init_file")
public func decoderNativePath(
  _ p: DecoderPointer, _ path: UnsafePointer<CChar>?, _ write: FLAC__StreamDecoderWriteCallback?,
  _ meta: FLAC__StreamDecoderMetadataCallback?, _ onError: FLAC__StreamDecoderErrorCallback?,
  _ client: UnsafeMutableRawPointer?
) -> FLAC__StreamDecoderInitStatus {
  guard let file = path.map({ fopen($0, "rb") }) ?? flacSwiftStandardInput() else {
    return FLAC__STREAM_DECODER_INIT_STATUS_ERROR_OPENING_FILE
  }
  let status = startDecoder(p, file, nil, nil, write, meta, onError, client)
  if status != FLAC__STREAM_DECODER_INIT_STATUS_OK && path != nil { fclose(file) }
  return status
}
@_cdecl("FLAC__stream_decoder_init_FILE")
public func decoderNativeFILE(
  _ p: DecoderPointer, _ file: UnsafeMutablePointer<FILE>?,
  _ write: FLAC__StreamDecoderWriteCallback?, _ meta: FLAC__StreamDecoderMetadataCallback?,
  _ onError: FLAC__StreamDecoderErrorCallback?, _ client: UnsafeMutableRawPointer?
) -> FLAC__StreamDecoderInitStatus {
  return startDecoder(p, file, nil, nil, write, meta, onError, client)
}
@_cdecl("FLAC__stream_decoder_init_stream")
public func decoderNativeStream(
  _ p: DecoderPointer, _ read: FLAC__StreamDecoderReadCallback?,
  _ seek: FLAC__StreamDecoderSeekCallback?,
  _ tell: FLAC__StreamDecoderTellCallback?, _ length: FLAC__StreamDecoderLengthCallback?,
  _ eof: FLAC__StreamDecoderEofCallback?, _ write: FLAC__StreamDecoderWriteCallback?,
  _ meta: FLAC__StreamDecoderMetadataCallback?, _ onError: FLAC__StreamDecoderErrorCallback?,
  _ client: UnsafeMutableRawPointer?
) -> FLAC__StreamDecoderInitStatus {
  guard seek == nil || (tell != nil && length != nil && eof != nil) else {
    return FLAC__STREAM_DECODER_INIT_STATUS_INVALID_CALLBACKS
  }
  let state = decoderState(p)
  guard state.stream == nil else { return FLAC__STREAM_DECODER_INIT_STATUS_ALREADY_INITIALIZED }
  state.tell = tell
  state.length = length
  return startDecoder(p, nil, read, seek, write, meta, onError, client)
}

@_cdecl("FLAC__stream_decoder_init_ogg_file")
public func decoderOggPath(
  _ p: DecoderPointer, _ path: UnsafePointer<CChar>?, _ write: FLAC__StreamDecoderWriteCallback?,
  _ meta: FLAC__StreamDecoderMetadataCallback?, _ onError: FLAC__StreamDecoderErrorCallback?,
  _ client: UnsafeMutableRawPointer?
) -> FLAC__StreamDecoderInitStatus {
  decoderState(p).ogg = true
  guard let file = path.map({ fopen($0, "rb") }) ?? flacSwiftStandardInput() else {
    return FLAC__STREAM_DECODER_INIT_STATUS_ERROR_OPENING_FILE
  }
  let status = startDecoder(p, file, nil, nil, write, meta, onError, client)
  if status != FLAC__STREAM_DECODER_INIT_STATUS_OK && path != nil { fclose(file) }
  return status
}
@_cdecl("FLAC__stream_decoder_init_ogg_FILE")
public func decoderOggFILE(
  _ p: DecoderPointer, _ file: UnsafeMutablePointer<FILE>?,
  _ write: FLAC__StreamDecoderWriteCallback?, _ meta: FLAC__StreamDecoderMetadataCallback?,
  _ onError: FLAC__StreamDecoderErrorCallback?, _ client: UnsafeMutableRawPointer?
) -> FLAC__StreamDecoderInitStatus {
  decoderState(p).ogg = true
  return startDecoder(p, file, nil, nil, write, meta, onError, client)
}
@_cdecl("FLAC__stream_decoder_init_ogg_stream")
public func decoderOggStream(
  _ p: DecoderPointer, _ read: FLAC__StreamDecoderReadCallback?,
  _ seek: FLAC__StreamDecoderSeekCallback?,
  _ tell: FLAC__StreamDecoderTellCallback?, _ length: FLAC__StreamDecoderLengthCallback?,
  _ eof: FLAC__StreamDecoderEofCallback?, _ write: FLAC__StreamDecoderWriteCallback?,
  _ meta: FLAC__StreamDecoderMetadataCallback?, _ onError: FLAC__StreamDecoderErrorCallback?,
  _ client: UnsafeMutableRawPointer?
) -> FLAC__StreamDecoderInitStatus {
  decoderState(p).ogg = true
  guard seek == nil || (tell != nil && length != nil && eof != nil) else {
    return FLAC__STREAM_DECODER_INIT_STATUS_INVALID_CALLBACKS
  }
  let state = decoderState(p)
  guard state.stream == nil else { return FLAC__STREAM_DECODER_INIT_STATUS_ALREADY_INITIALIZED }
  state.tell = tell
  state.length = length
  return startDecoder(p, nil, read, seek, write, meta, onError, client)
}
