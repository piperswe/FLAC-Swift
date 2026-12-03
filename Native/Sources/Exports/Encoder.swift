import CFLAC
import FLAC
import Foundation

public typealias EncoderPointer = UnsafeMutablePointer<FLAC__StreamEncoder>
public typealias ConstEncoder = UnsafePointer<FLAC__StreamEncoder>

final class EncoderState {
  var codec: FLACEncoder?
  var state = FLAC__STREAM_ENCODER_UNINITIALIZED
  var options = try! EncoderOptions()
  var channels: UInt32 = 2, depth: UInt32 = 16, rate: UInt32 = 44100
  var estimate: UInt64 = 0, serial: UInt32 = 0
  var metadata: [MetadataBlock] = []
  var file: UnsafeMutablePointer<FILE>?
  var ownsFile = false
  var client: UnsafeMutableRawPointer?
  var bytes: UInt64 = 0, samples: UInt64 = 0, frame: UInt32 = 0
  var progress: FLAC__StreamEncoderProgressCallback?
  var onMetadata: FLAC__StreamEncoderMetadataCallback?
  var info: StreamInfo?
  var streamable = true
  func closeFile() {
    if let file { if ownsFile { fclose(file) } else { fflush(file) } }
    file = nil
  }
  deinit { closeFile() }
}

func encoderState(_ p: ConstEncoder) -> EncoderState {
  Unmanaged<EncoderState>.fromOpaque(UnsafeRawPointer(p.pointee.private_)).takeUnretainedValue()
}

@_cdecl("FLAC__stream_encoder_new")
public func encoderNew() -> EncoderPointer {
  let p = EncoderPointer.allocate(capacity: 1)
  p.initialize(to: FLAC__StreamEncoder())
  p.pointee.private_ = OpaquePointer(Unmanaged.passRetained(EncoderState()).toOpaque())
  return p
}
@_cdecl("FLAC__stream_encoder_delete")
public func encoderDelete(_ p: EncoderPointer?) {
  guard let p else { return }
  let state = encoderState(p)
  if state.codec != nil { _ = encoderFinish(p) }
  Unmanaged<EncoderState>.fromOpaque(UnsafeRawPointer(p.pointee.private_)).release()
  p.deinitialize(count: 1)
  p.deallocate()
}
@_cdecl("FLAC__stream_encoder_get_state")
public func encoderGetState(_ p: ConstEncoder) -> FLAC__StreamEncoderState { encoderState(p).state }

@_cdecl("FLAC__stream_encoder_set_compression_level")
public func encoderLevel(_ p: EncoderPointer, _ level: UInt32) -> Int32 {
  let state = encoderState(p)
  guard state.codec == nil else { return 0 }
  var options = try! EncoderOptions(level: Int(min(8, level)))
  options.verify = state.options.verify
  options.threads = state.options.threads
  state.options = options
  return 1
}
@_cdecl("FLAC__stream_encoder_set_ogg_serial_number")
public func encoderSerial(_ p: EncoderPointer, _ serial: Int) -> Int32 {
  let s = encoderState(p)
  guard s.codec == nil else { return 0 }
  s.serial = UInt32(truncatingIfNeeded: serial)
  return 1
}
@_cdecl("FLAC__stream_encoder_set_metadata")
public func encoderMetadata(
  _ p: EncoderPointer, _ blocks: UnsafeMutablePointer<MetadataPointer?>?, _ count: UInt32
) -> Int32 {
  let s = encoderState(p)
  guard s.codec == nil, blocks != nil || count == 0 else { return 0 }
  do {
    s.metadata = try UnsafeBufferPointer(start: blocks, count: Int(count)).map {
      guard let b = $0 else { throw FLACError.invalid("metadata pointer") }
      return try swiftBlock(b)
    }
    return 1
  } catch { return 0 }
}

private func startEncoder(
  _ p: EncoderPointer, ogg: Bool, write: @escaping ([UInt8]) throws -> Void,
  rewrite: (([UInt8]) throws -> Void)?
) -> FLAC__StreamEncoderInitStatus {
  let s = encoderState(p)
  guard s.codec == nil else { return FLAC__STREAM_ENCODER_INIT_STATUS_ALREADY_INITIALIZED }
  guard (1...8).contains(s.channels) else {
    return FLAC__STREAM_ENCODER_INIT_STATUS_INVALID_NUMBER_OF_CHANNELS
  }
  guard (4...32).contains(s.depth) else {
    return FLAC__STREAM_ENCODER_INIT_STATUS_INVALID_BITS_PER_SAMPLE
  }
  guard (1...1_048_575).contains(s.rate) else {
    return FLAC__STREAM_ENCODER_INIT_STATUS_INVALID_SAMPLE_RATE
  }
  guard (16...65535).contains(s.options.blockSize) else {
    return FLAC__STREAM_ENCODER_INIT_STATUS_INVALID_BLOCK_SIZE
  }
  do {
    let f = try PCMFormat(
      sampleRate: Int(s.rate), channels: Int(s.channels), bitsPerSample: Int(s.depth))
    s.bytes = 0
    s.samples = 0
    s.frame = 0
    s.codec = try FLACEncoder(
      format: f, options: s.options, container: ogg ? .ogg(serialNumber: s.serial) : .native,
      metadata: s.metadata, estimatedSamples: s.estimate,
      write: write, rewriteHeader: rewrite)
    s.state = FLAC__STREAM_ENCODER_OK
    return FLAC__STREAM_ENCODER_INIT_STATUS_OK
  } catch {
    s.state = FLAC__STREAM_ENCODER_CLIENT_ERROR
    return FLAC__STREAM_ENCODER_INIT_STATUS_ENCODER_ERROR
  }
}

func initEncoderFile(
  _ p: EncoderPointer, _ f: UnsafeMutablePointer<FILE>, _ owns: Bool, _ ogg: Bool,
  _ callback: FLAC__StreamEncoderProgressCallback?, _ client: UnsafeMutableRawPointer?
) -> FLAC__StreamEncoderInitStatus {
  let state = encoderState(p)
  guard state.codec == nil else {
    if owns { fclose(f) }
    return FLAC__STREAM_ENCODER_INIT_STATUS_ALREADY_INITIALIZED
  }
  state.onMetadata = nil
  state.file = f
  state.ownsFile = owns
  state.progress = callback
  state.client = client
  let offset = ftello(f)
  func write(_ bytes: [UInt8]) throws {
    guard bytes.withUnsafeBytes({ fwrite($0.baseAddress, 1, $0.count, f) }) == bytes.count else {
      throw FLACError.invalid("file write")
    }
  }
  let status = startEncoder(
    p, ogg: ogg,
    write: { [unowned state] bytes in
      try write(bytes)
      state.bytes += UInt64(bytes.count)
    },
    rewrite: offset < 0
      ? nil
      : { bytes in
        let end = ftello(f)
        guard fseeko(f, offset, SEEK_SET) == 0 else { throw FLACError.invalid("file seek") }
        try write(bytes)
        guard fseeko(f, end, SEEK_SET) == 0 else { throw FLACError.invalid("file seek") }
      })
  if status != FLAC__STREAM_ENCODER_INIT_STATUS_OK { state.closeFile() }
  return status
}
@_cdecl("FLAC__stream_encoder_process_interleaved")
public func encoderProcess(_ p: EncoderPointer, _ input: UnsafePointer<Int32>?, _ count: UInt32)
  -> Int32
{
  let s = encoderState(p)
  guard let codec = s.codec, input != nil || count == 0 else { return 0 }
  do {
    try codec.feed(
      interleaved: Array(UnsafeBufferPointer(start: input, count: Int(count) * Int(s.channels))))
    s.samples += UInt64(count)
    s.frame = UInt32(truncatingIfNeeded: s.samples / UInt64(s.options.blockSize))
    s.progress?(
      p, s.bytes, s.samples, s.frame, UInt32(clamping: s.estimate / UInt64(s.options.blockSize)),
      s.client)
    return 1
  } catch {
    s.state = FLAC__STREAM_ENCODER_CLIENT_ERROR
    return 0
  }
}
@_cdecl("FLAC__stream_encoder_process")
public func encoderPlanar(
  _ p: EncoderPointer, _ input: UnsafePointer<UnsafePointer<Int32>?>?, _ n: UInt32
) -> Int32 {
  let s = encoderState(p)
  guard s.codec != nil, let input else { return 0 }
  var pcm: [Int32] = []
  for i in 0..<Int(n) {
    for c in 0..<Int(s.channels) {
      guard let plane = input[c] else { return 0 }
      pcm.append(plane[i])
    }
  }
  return pcm.withUnsafeBufferPointer { encoderProcess(p, $0.baseAddress, n) }
}
@_cdecl("FLAC__stream_encoder_finish")
public func encoderFinish(_ p: EncoderPointer) -> Int32 {
  let s = encoderState(p)
  guard let codec = s.codec else { return 1 }
  defer {
    s.codec = nil
    s.closeFile()
  }
  do {
    try codec.finish()
    if let f = s.file, fflush(f) != 0 { throw FLACError.invalid("flush") }
    if let callback = s.onMetadata, let info = codec.finalStreamInfo {
      let block = try nativeBlock(.streamInfo(info))
      defer { deleteMetadata(block) }
      callback(p, block, s.client)
    }
    s.state = FLAC__STREAM_ENCODER_UNINITIALIZED
    return 1
  } catch {
    s.state = FLAC__STREAM_ENCODER_CLIENT_ERROR
    return 0
  }
}

func initEncoderCallbacks(
  _ p: EncoderPointer, _ ogg: Bool, _ callback: FLAC__StreamEncoderWriteCallback?,
  _ seek: FLAC__StreamEncoderSeekCallback?, _ tell: FLAC__StreamEncoderTellCallback?,
  _ onMetadata: FLAC__StreamEncoderMetadataCallback?, _ client: UnsafeMutableRawPointer?
) -> FLAC__StreamEncoderInitStatus {
  guard let callback, seek == nil || tell != nil else {
    return FLAC__STREAM_ENCODER_INIT_STATUS_INVALID_CALLBACKS
  }
  let s = encoderState(p)
  guard s.codec == nil else { return FLAC__STREAM_ENCODER_INIT_STATUS_ALREADY_INITIALIZED }
  s.client = client
  s.onMetadata = onMetadata
  var initial: UInt64 = 0
  let seekable = seek != nil && tell?(p, &initial, client) == FLAC__STREAM_ENCODER_TELL_STATUS_OK
  func send(_ bytes: [UInt8], rewriting: Bool) throws {
    var samples: UInt32 = 0
    if !rewriting && bytes.starts(with: [255, 248]) {
      let code = bytes[2] >> 4
      var index = 4
      let leading = (~bytes[index]).leadingZeroBitCount
      index += max(1, leading)
      if code == 6 {
        samples = UInt32(bytes[index]) + 1
      } else if code == 7 {
        samples = (UInt32(bytes[index]) << 8 | UInt32(bytes[index + 1])) + 1
      } else {
        samples =
          [0, 192, 576, 1152, 2304, 4608, 0, 0, 256, 512, 1024, 2048, 4096, 8192, 16384, 32768][
            Int(code)]
      }
    }
    let status = bytes.withUnsafeBufferPointer {
      callback(p, $0.baseAddress, $0.count, samples, s.frame, client)
    }
    guard status == FLAC__STREAM_ENCODER_WRITE_STATUS_OK else {
      throw FLACError.invalid("write callback")
    }
    if !rewriting { s.bytes += UInt64(bytes.count) }
  }
  return startEncoder(
    p, ogg: ogg, write: { try send($0, rewriting: false) },
    rewrite: seekable
      ? { bytes in
        guard seek?(p, initial, client) == FLAC__STREAM_ENCODER_SEEK_STATUS_OK else {
          throw FLACError.invalid("seek callback")
        }
        try send(bytes, rewriting: true)
        guard seek?(p, initial + s.bytes, client) == FLAC__STREAM_ENCODER_SEEK_STATUS_OK else {
          throw FLACError.invalid("seek callback")
        }
      } : nil)
}
