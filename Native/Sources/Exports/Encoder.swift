import CFLAC
@_spi(Native) import FLAC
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
  var bytes: UInt64 = 0, samples: UInt64 = 0
  var progress: FLAC__StreamEncoderProgressCallback?
  var onMetadata: FLAC__StreamEncoderMetadataCallback?
  var info: StreamInfo?
  var streamable = true
  init() { options.blockSize = 0 }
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
  state.codec = nil
  state.closeFile()
  Unmanaged<EncoderState>.fromOpaque(UnsafeRawPointer(p.pointee.private_)).release()
  p.deinitialize(count: 1)
  p.deallocate()
}
@_cdecl("FLAC__stream_encoder_get_state")
public func encoderGetState(_ p: ConstEncoder) -> FLAC__StreamEncoderState { encoderState(p).state }

@_cdecl("FLAC__stream_encoder_get_resolved_state_string")
public func encoderResolvedState(_ p: ConstEncoder) -> UnsafePointer<CChar>? {
  flacSwiftEncoderStateString(encoderGetState(p))
}

@_cdecl("FLAC__stream_encoder_set_compression_level")
public func encoderLevel(_ p: EncoderPointer, _ level: UInt32) -> Int32 {
  let state = encoderState(p)
  guard state.codec == nil else { return 0 }
  var options = try! EncoderOptions(level: Int(min(8, level)))
  options.verify = state.options.verify
  options.blockSize = state.options.blockSize
  options.limitMinimumBitrate = state.options.limitMinimumBitrate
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
  if s.options.blockSize == 0 { s.options.blockSize = s.options.maximumLPCOrder == 0 ? 1152 : 4096 }
  guard (16...65535).contains(s.options.blockSize) else {
    return FLAC__STREAM_ENCODER_INIT_STATUS_INVALID_BLOCK_SIZE
  }
  guard s.options.maximumLPCOrder <= 32 else {
    return FLAC__STREAM_ENCODER_INIT_STATUS_INVALID_MAX_LPC_ORDER
  }
  guard s.options.blockSize >= s.options.maximumLPCOrder else {
    return FLAC__STREAM_ENCODER_INIT_STATUS_BLOCK_SIZE_TOO_SMALL_FOR_LPC_ORDER
  }
  guard s.options.coefficientPrecision == 0 || (5...15).contains(s.options.coefficientPrecision)
  else {
    return FLAC__STREAM_ENCODER_INIT_STATUS_INVALID_QLP_COEFF_PRECISION
  }
  do {
    let f = try PCMFormat(
      sampleRate: Int(s.rate), channels: Int(s.channels), bitsPerSample: Int(s.depth))
    if s.streamable && !s.options.isStreamableSubset(format: f) {
      return FLAC__STREAM_ENCODER_INIT_STATUS_NOT_STREAMABLE
    }
    if f.channels != 2 { s.options.midSide = false }
    if !s.options.midSide { s.options.looseMidSide = false }
    s.options.maximumPartitionOrder = min(15, s.options.maximumPartitionOrder)
    s.options.minimumPartitionOrder = min(
      s.options.minimumPartitionOrder, s.options.maximumPartitionOrder)
    s.bytes = 0
    s.samples = 0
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
    return FLAC__STREAM_ENCODER_INIT_STATUS_ALREADY_INITIALIZED
  }
  state.onMetadata = nil
  state.file = f
  state.ownsFile = owns && f != flacSwiftStandardOutput()
  state.progress = callback
  state.client = client
  let offset = f == flacSwiftStandardOutput() ? -1 : ftello(f)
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
      if let codec = state.codec, codec.writingSamples > 0 {
        let granule: UInt64
        if ogg {
          granule = bytes.withUnsafeBytes {
            UInt64(littleEndian: $0.loadUnaligned(fromByteOffset: 6, as: UInt64.self))
          }
          guard granule != .max else { return }
        } else {
          granule = state.samples + UInt64(codec.writingSamples)
        }
        state.samples = granule
        let block = UInt64(state.options.blockSize)
        let estimate = state.estimate / block + (state.estimate % block == 0 ? 0 : 1)
        state.progress?(
          p, state.bytes, granule, codec.writingFrame + 1, UInt32(clamping: estimate), state.client)
      }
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
    let previous = Unmanaged<EncoderState>.fromOpaque(UnsafeRawPointer(p.pointee.private_))
    p.pointee.private_ = OpaquePointer(Unmanaged.passRetained(EncoderState()).toOpaque())
    previous.release()
    return 1
  } catch {
    s.state = FLAC__STREAM_ENCODER_CLIENT_ERROR
    return 0
  }
}

func initEncoderCallbacks(
  _ p: EncoderPointer, _ ogg: Bool, _ callback: FLAC__StreamEncoderWriteCallback?,
  _ seek: FLAC__StreamEncoderSeekCallback?, _ tell: FLAC__StreamEncoderTellCallback?,
  _ onMetadata: FLAC__StreamEncoderMetadataCallback?, _ client: UnsafeMutableRawPointer?,
  read: FLAC__StreamEncoderReadCallback? = nil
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
  var originalHeader: [UInt8] = []
  func pageBounds(_ bytes: [UInt8], at start: Int) -> (body: Int, end: Int) {
    let segments = start + 27
    let body = segments + Int(bytes[start + 26])
    return (body, body + bytes[segments..<body].reduce(0) { $0 + Int($1) })
  }
  func send(_ bytes: [UInt8], rewriting: Bool) throws {
    let frame = rewriting ? 0 : s.codec?.writingFrame ?? 0
    func chunk(_ range: Range<Int>, samples: UInt32 = 0) throws {
      let status = bytes.withUnsafeBufferPointer { buffer in
        callback(
          p, buffer.baseAddress?.advanced(by: range.lowerBound), range.count, samples, frame, client
        )
      }
      guard status == FLAC__STREAM_ENCODER_WRITE_STATUS_OK else {
        throw FLACError.invalid("write callback")
      }
    }
    if ogg {
      // libFLAC calls the client once for the header and once for the body of each page.
      var start = 0
      while start < bytes.count {
        let (body, end) = pageBounds(bytes, at: start)
        let granule = bytes.withUnsafeBytes {
          UInt64(littleEndian: $0.loadUnaligned(fromByteOffset: start + 6, as: UInt64.self))
        }
        var samples: UInt32 = 0
        if !rewriting && granule != .max {
          samples = UInt32(truncatingIfNeeded: granule - s.samples)
          s.samples = granule
        }
        try chunk(start..<body)
        try chunk(body..<end, samples: samples)
        start = end
      }
    } else if bytes.starts(with: [102, 76, 97, 67]) {
      try chunk(0..<4)
      var start = 4
      while start < bytes.count {
        let size = Int(bytes[start + 1]) << 16 | Int(bytes[start + 2]) << 8 | Int(bytes[start + 3])
        let end = start + 4 + size
        try chunk(start..<end)
        start = end
      }
    } else {
      try chunk(bytes.indices, samples: rewriting ? 0 : s.codec?.writingSamples ?? 0)
    }
    if !rewriting { s.bytes += UInt64(bytes.count) }
  }
  return startEncoder(
    p, ogg: ogg,
    write: { bytes in
      if ogg && seekable && s.codec == nil { originalHeader = bytes }
      try send(bytes, rewriting: false)
    },
    rewrite: seekable
      ? { bytes in
        let result = seek?(p, initial, client)
        if result == FLAC__STREAM_ENCODER_SEEK_STATUS_UNSUPPORTED { return }
        guard result == FLAC__STREAM_ENCODER_SEEK_STATUS_OK else {
          throw FLACError.invalid("seek callback")
        }
        if ogg {
          guard let read else { return }
          var start = 0
          while start < bytes.count {
            let end = pageBounds(bytes, at: start).end
            defer { start = end }
            guard !originalHeader[start..<end].elementsEqual(bytes[start..<end]) else { continue }
            let position = initial + UInt64(start)
            guard seek?(p, position, client) == FLAC__STREAM_ENCODER_SEEK_STATUS_OK else {
              throw FLACError.invalid("seek callback")
            }
            var page = [UInt8](repeating: 0, count: end - start)
            var offset = 0
            while offset < page.count {
              var count = page.count - offset
              let status = page.withUnsafeMutableBufferPointer {
                read(p, $0.baseAddress!.advanced(by: offset), &count, client)
              }
              if status == FLAC__STREAM_ENCODER_READ_STATUS_UNSUPPORTED { return }
              guard
                status == FLAC__STREAM_ENCODER_READ_STATUS_CONTINUE
                  || status == FLAC__STREAM_ENCODER_READ_STATUS_END_OF_STREAM,
                count > 0, count <= page.count - offset
              else { throw FLACError.invalid("Ogg read callback") }
              offset += count
            }
            guard page.elementsEqual(originalHeader[start..<end]) else {
              throw FLACError.invalid("Ogg header changed")
            }
            guard seek?(p, position, client) == FLAC__STREAM_ENCODER_SEEK_STATUS_OK else {
              throw FLACError.invalid("seek callback")
            }
            try send(Array(bytes[start..<end]), rewriting: true)
          }
        } else {
          try send(bytes, rewriting: true)
        }
        guard seek?(p, initial + s.bytes, client) == FLAC__STREAM_ENCODER_SEEK_STATUS_OK else {
          throw FLACError.invalid("seek callback")
        }
      } : nil)
}
