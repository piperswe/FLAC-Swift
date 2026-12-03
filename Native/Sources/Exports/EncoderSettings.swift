import CFLAC
import FLAC
import Foundation

@_cdecl("FLAC__stream_encoder_set_channels")
public func setChannels(_ p: EncoderPointer, _ value: UInt32) -> Int32 {
  let state = encoderState(p)
  guard state.codec == nil else { return 0 }
  state.channels = value
  return 1
}
@_cdecl("FLAC__stream_encoder_get_channels")
public func getChannels(_ p: ConstEncoder) -> UInt32 { encoderState(p).channels }

@_cdecl("FLAC__stream_encoder_set_bits_per_sample")
public func setBitsPerSample(_ p: EncoderPointer, _ value: UInt32) -> Int32 {
  let state = encoderState(p)
  guard state.codec == nil else { return 0 }
  state.depth = value
  return 1
}
@_cdecl("FLAC__stream_encoder_get_bits_per_sample")
public func getBitsPerSample(_ p: ConstEncoder) -> UInt32 { encoderState(p).depth }

@_cdecl("FLAC__stream_encoder_set_sample_rate")
public func setSampleRate(_ p: EncoderPointer, _ value: UInt32) -> Int32 {
  let state = encoderState(p)
  guard state.codec == nil else { return 0 }
  state.rate = value
  return 1
}
@_cdecl("FLAC__stream_encoder_get_sample_rate")
public func getSampleRate(_ p: ConstEncoder) -> UInt32 { encoderState(p).rate }

@_cdecl("FLAC__stream_encoder_set_total_samples_estimate")
public func setTotalSamplesEstimate(_ p: EncoderPointer, _ value: UInt64) -> Int32 {
  let state = encoderState(p)
  guard state.codec == nil else { return 0 }
  state.estimate = value
  return 1
}
@_cdecl("FLAC__stream_encoder_get_total_samples_estimate")
public func getTotalSamplesEstimate(_ p: ConstEncoder) -> UInt64 { encoderState(p).estimate }

@_cdecl("FLAC__stream_encoder_set_verify")
public func setVerify(_ p: EncoderPointer, _ value: Int32) -> Int32 {
  let state = encoderState(p)
  guard state.codec == nil else { return 0 }
  state.options.verify = value != 0
  return 1
}
@_cdecl("FLAC__stream_encoder_get_verify")
public func getVerify(_ p: ConstEncoder) -> Int32 { encoderState(p).options.verify ? 1 : 0 }

@_cdecl("FLAC__stream_encoder_set_streamable_subset")
public func setStreamableSubset(_ p: EncoderPointer, _ value: Int32) -> Int32 {
  let state = encoderState(p)
  guard state.codec == nil else { return 0 }
  state.streamable = value != 0
  return 1
}
@_cdecl("FLAC__stream_encoder_get_streamable_subset")
public func getStreamableSubset(_ p: ConstEncoder) -> Int32 { encoderState(p).streamable ? 1 : 0 }

@_cdecl("FLAC__stream_encoder_set_do_mid_side_stereo")
public func setDoMidSideStereo(_ p: EncoderPointer, _ value: Int32) -> Int32 {
  let state = encoderState(p)
  guard state.codec == nil else { return 0 }
  state.options.midSide = value != 0
  return 1
}
@_cdecl("FLAC__stream_encoder_get_do_mid_side_stereo")
public func getDoMidSideStereo(_ p: ConstEncoder) -> Int32 {
  encoderState(p).options.midSide ? 1 : 0
}

@_cdecl("FLAC__stream_encoder_set_loose_mid_side_stereo")
public func setLooseMidSideStereo(_ p: EncoderPointer, _ value: Int32) -> Int32 {
  let state = encoderState(p)
  guard state.codec == nil else { return 0 }
  state.options.looseMidSide = value != 0
  return 1
}
@_cdecl("FLAC__stream_encoder_get_loose_mid_side_stereo")
public func getLooseMidSideStereo(_ p: ConstEncoder) -> Int32 {
  encoderState(p).options.looseMidSide ? 1 : 0
}

@_cdecl("FLAC__stream_encoder_set_do_exhaustive_model_search")
public func setDoExhaustiveModelSearch(_ p: EncoderPointer, _ value: Int32) -> Int32 {
  let state = encoderState(p)
  guard state.codec == nil else { return 0 }
  state.options.exhaustiveModelSearch = value != 0
  return 1
}
@_cdecl("FLAC__stream_encoder_get_do_exhaustive_model_search")
public func getDoExhaustiveModelSearch(_ p: ConstEncoder) -> Int32 {
  encoderState(p).options.exhaustiveModelSearch ? 1 : 0
}

@_cdecl("FLAC__stream_encoder_set_blocksize")
public func setBlocksize(_ p: EncoderPointer, _ value: UInt32) -> Int32 {
  let state = encoderState(p)
  guard state.codec == nil else { return 0 }
  state.options.blockSize = Int(value)
  return 1
}
@_cdecl("FLAC__stream_encoder_get_blocksize")
public func getBlocksize(_ p: ConstEncoder) -> UInt32 { UInt32(encoderState(p).options.blockSize) }

@_cdecl("FLAC__stream_encoder_set_max_lpc_order")
public func setMaxLpcOrder(_ p: EncoderPointer, _ value: UInt32) -> Int32 {
  let state = encoderState(p)
  guard state.codec == nil else { return 0 }
  state.options.maximumLPCOrder = Int(value)
  return 1
}
@_cdecl("FLAC__stream_encoder_get_max_lpc_order")
public func getMaxLpcOrder(_ p: ConstEncoder) -> UInt32 {
  UInt32(encoderState(p).options.maximumLPCOrder)
}

@_cdecl("FLAC__stream_encoder_set_qlp_coeff_precision")
public func setQlpCoeffPrecision(_ p: EncoderPointer, _ value: UInt32) -> Int32 {
  let state = encoderState(p)
  guard state.codec == nil else { return 0 }
  state.options.coefficientPrecision = Int(value)
  return 1
}
@_cdecl("FLAC__stream_encoder_get_qlp_coeff_precision")
public func getQlpCoeffPrecision(_ p: ConstEncoder) -> UInt32 {
  UInt32(encoderState(p).options.coefficientPrecision)
}

@_cdecl("FLAC__stream_encoder_set_max_residual_partition_order")
public func setMaxResidualPartitionOrder(_ p: EncoderPointer, _ value: UInt32) -> Int32 {
  let state = encoderState(p)
  guard state.codec == nil else { return 0 }
  state.options.maximumPartitionOrder = Int(value)
  return 1
}
@_cdecl("FLAC__stream_encoder_get_max_residual_partition_order")
public func getMaxResidualPartitionOrder(_ p: ConstEncoder) -> UInt32 {
  UInt32(encoderState(p).options.maximumPartitionOrder)
}

private func encoderPath(
  _ p: EncoderPointer, _ path: UnsafePointer<CChar>?, _ ogg: Bool,
  _ callback: FLAC__StreamEncoderProgressCallback?, _ client: UnsafeMutableRawPointer?
) -> FLAC__StreamEncoderInitStatus {
  let state = encoderState(p)
  guard state.codec == nil else { return FLAC__STREAM_ENCODER_INIT_STATUS_ALREADY_INITIALIZED }
  let file = path.map { fopen($0, "w+b") } ?? flacSwiftStandardOutput()
  guard let file else {
    state.state = FLAC__STREAM_ENCODER_IO_ERROR
    return FLAC__STREAM_ENCODER_INIT_STATUS_ENCODER_ERROR
  }
  return initEncoderFile(p, file, path != nil, ogg, callback, client)
}
@_cdecl("FLAC__stream_encoder_init_file")
public func initNativePath(
  _ p: EncoderPointer, _ path: UnsafePointer<CChar>?,
  _ callback: FLAC__StreamEncoderProgressCallback?, _ client: UnsafeMutableRawPointer?
) -> FLAC__StreamEncoderInitStatus {
  return encoderPath(p, path, false, callback, client)
}
@_cdecl("FLAC__stream_encoder_init_FILE")
public func initNativeFILE(
  _ p: EncoderPointer, _ file: UnsafeMutablePointer<FILE>?,
  _ callback: FLAC__StreamEncoderProgressCallback?, _ client: UnsafeMutableRawPointer?
) -> FLAC__StreamEncoderInitStatus {
  guard let file else { return FLAC__STREAM_ENCODER_INIT_STATUS_INVALID_CALLBACKS }
  return initEncoderFile(p, file, true, false, callback, client)
}
@_cdecl("FLAC__stream_encoder_init_stream")
public func initNativeStream(
  _ p: EncoderPointer, _ write: FLAC__StreamEncoderWriteCallback?,
  _ seek: FLAC__StreamEncoderSeekCallback?, _ tell: FLAC__StreamEncoderTellCallback?,
  _ meta: FLAC__StreamEncoderMetadataCallback?, _ client: UnsafeMutableRawPointer?
) -> FLAC__StreamEncoderInitStatus {
  return initEncoderCallbacks(p, false, write, seek, tell, meta, client)
}

@_cdecl("FLAC__stream_encoder_init_ogg_file")
public func initOggPath(
  _ p: EncoderPointer, _ path: UnsafePointer<CChar>?,
  _ callback: FLAC__StreamEncoderProgressCallback?, _ client: UnsafeMutableRawPointer?
) -> FLAC__StreamEncoderInitStatus {
  return encoderPath(p, path, true, callback, client)
}
@_cdecl("FLAC__stream_encoder_init_ogg_FILE")
public func initOggFILE(
  _ p: EncoderPointer, _ file: UnsafeMutablePointer<FILE>?,
  _ callback: FLAC__StreamEncoderProgressCallback?, _ client: UnsafeMutableRawPointer?
) -> FLAC__StreamEncoderInitStatus {
  guard let file else { return FLAC__STREAM_ENCODER_INIT_STATUS_INVALID_CALLBACKS }
  return initEncoderFile(p, file, true, true, callback, client)
}
@_cdecl("FLAC__stream_encoder_init_ogg_stream")
public func initOggStream(
  _ p: EncoderPointer, _ read: FLAC__StreamEncoderReadCallback?,
  _ write: FLAC__StreamEncoderWriteCallback?, _ seek: FLAC__StreamEncoderSeekCallback?,
  _ tell: FLAC__StreamEncoderTellCallback?, _ meta: FLAC__StreamEncoderMetadataCallback?,
  _ client: UnsafeMutableRawPointer?
) -> FLAC__StreamEncoderInitStatus {
  return initEncoderCallbacks(p, true, write, seek, tell, meta, client, read: read)
}

@_cdecl("FLAC__stream_encoder_set_num_threads")
public func encoderThreads(_ p: EncoderPointer, _ value: UInt32) -> UInt32 {
  let s = encoderState(p)
  guard s.codec == nil else {
    return UInt32(FLAC__STREAM_ENCODER_SET_NUM_THREADS_ALREADY_INITIALIZED)
  }
  guard value <= 128 else { return UInt32(FLAC__STREAM_ENCODER_SET_NUM_THREADS_TOO_MANY_THREADS) }
  s.options.threads = max(1, Int(value))
  return UInt32(FLAC__STREAM_ENCODER_SET_NUM_THREADS_OK)
}
@_cdecl("FLAC__stream_encoder_get_num_threads")
public func getThreads(_ p: ConstEncoder) -> UInt32 { UInt32(encoderState(p).options.threads) }

@_cdecl("FLAC__stream_encoder_get_min_residual_partition_order")
public func getMinResidualPartitionOrder(_ p: ConstEncoder) -> UInt32 {
  UInt32(encoderState(p).options.minimumPartitionOrder)
}
@_cdecl("FLAC__stream_encoder_set_min_residual_partition_order")
public func setMinResidualPartitionOrder(_ p: EncoderPointer, _ value: UInt32) -> Int32 {
  let s = encoderState(p)
  guard s.codec == nil else { return 0 }
  s.options.minimumPartitionOrder = Int(value)
  return 1
}

@_cdecl("FLAC__stream_encoder_get_do_qlp_coeff_prec_search")
public func getDoQlpCoeffPrecSearch(_ p: ConstEncoder) -> Int32 {
  encoderState(p).options.searchCoefficientPrecision ? 1 : 0
}
@_cdecl("FLAC__stream_encoder_set_do_qlp_coeff_prec_search")
public func setDoQlpCoeffPrecSearch(_ p: EncoderPointer, _ value: Int32) -> Int32 {
  let s = encoderState(p)
  guard s.codec == nil else { return 0 }
  s.options.searchCoefficientPrecision = value != 0
  return 1
}

@_cdecl("FLAC__stream_encoder_get_limit_min_bitrate")
public func getLimitMinBitrate(_ p: ConstEncoder) -> Int32 {
  encoderState(p).options.limitMinimumBitrate ? 1 : 0
}
@_cdecl("FLAC__stream_encoder_set_limit_min_bitrate")
public func setLimitMinBitrate(_ p: EncoderPointer, _ value: Int32) -> Int32 {
  let s = encoderState(p)
  guard s.codec == nil else { return 0 }
  s.options.limitMinimumBitrate = value != 0
  return 1
}

@_cdecl("FLAC__stream_encoder_get_rice_parameter_search_dist")
public func getRiceParameterSearchDist(_ p: ConstEncoder) -> UInt32 { 0 }
@_cdecl("FLAC__stream_encoder_set_rice_parameter_search_dist")
public func setRiceParameterSearchDist(_ p: EncoderPointer, _ value: UInt32) -> Int32 {
  let s = encoderState(p)
  guard s.codec == nil else { return 0 }
  return 1
}

@_cdecl("FLAC__stream_encoder_get_do_escape_coding")
public func getDoEscapeCoding(_ p: ConstEncoder) -> Int32 { 0 }
@_cdecl("FLAC__stream_encoder_set_do_escape_coding")
public func setDoEscapeCoding(_ p: EncoderPointer, _ value: Int32) -> Int32 {
  let s = encoderState(p)
  guard s.codec == nil else { return 0 }
  return 1
}

@_cdecl("FLAC__stream_encoder_get_verify_decoder_state")
public func verifyDecoderState(_ p: ConstEncoder) -> FLAC__StreamDecoderState {
  let s = encoderState(p)
  return s.codec != nil && s.options.verify
    ? FLAC__STREAM_DECODER_SEARCH_FOR_FRAME_SYNC : FLAC__STREAM_DECODER_UNINITIALIZED
}

@_cdecl("FLAC__stream_encoder_get_verify_decoder_error_stats")
public func verifyDecoderError(
  _ p: ConstEncoder, _ absolute: UnsafeMutablePointer<UInt64>?,
  _ frame: UnsafeMutablePointer<UInt32>?,
  _ channel: UnsafeMutablePointer<UInt32>?, _ sample: UnsafeMutablePointer<UInt32>?,
  _ expected: UnsafeMutablePointer<Int32>?, _ got: UnsafeMutablePointer<Int32>?
) {
  let e = encoderState(p).codec?.verificationFailure
  absolute?.pointee = e?.absoluteSample ?? 0
  frame?.pointee = e?.frame ?? 0
  channel?.pointee = e?.channel ?? 0
  sample?.pointee = e?.sample ?? 0
  expected?.pointee = e?.expected ?? 0
  got?.pointee = e?.got ?? 0
}

@_cdecl("FLAC__stream_encoder_set_apodization")
public func encoderSetWindow(_ p: EncoderPointer, _ specification: UnsafePointer<CChar>?) -> Int32 {
  let s = encoderState(p)
  guard s.codec == nil, let specification else { return 0 }
  s.options.setApodization(String(cString: specification))
  return 1
}
