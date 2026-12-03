import CFLAC
@_spi(Native) import FLAC
import Foundation

public typealias DecoderPointer = UnsafeMutablePointer<FLAC__StreamDecoder>
public typealias ConstDecoder = UnsafePointer<FLAC__StreamDecoder>

private enum DecoderIOFailure: Error { case read, write }

private enum DecodeEvent {
  case metadata(MetadataBlock, Bool, Int)
  case frame(PCMFrame)
  case endLink(UInt64)
  case recovery(FLACDecoder.RecoveryIssue)
}
final class DecoderState {
  var state = FLAC__STREAM_DECODER_UNINITIALIZED
  var md5 = false
  var checksum = PCMChecksum()
  var expectedMD5: [UInt8]?
  var checksumEnabled = false
  var checksumMatches: Bool { expectedMD5.map { checksum.digest() == $0 } ?? true }
  var chained = false, ogg = false
  var serial: UInt32?
  var position: UInt64 = 0
  var bytesRead: UInt64 = 0
  var linkLengths: [UInt64] = []
  var indexedLengths: [UInt64] = []
  var tell: FLAC__StreamDecoderTellCallback?
  var length: FLAC__StreamDecoderLengthCallback?
  var filter: Set<UInt32> = [0]
  var applicationFilter: [UInt32: Bool] = [:]
  var client: UnsafeMutableRawPointer?
  var read: FLAC__StreamDecoderReadCallback?
  var seek: FLAC__StreamDecoderSeekCallback?
  var write: FLAC__StreamDecoderWriteCallback?
  var meta: FLAC__StreamDecoderMetadataCallback?
  var onError: FLAC__StreamDecoderErrorCallback?
  var file: UnsafeMutablePointer<FILE>?
  var stream: FLACDecoder?
  fileprivate var events: [DecodeEvent] = []
  var eof = false, valid = true
  var readAborted = false
  var total: UInt64 = 0, sample: UInt64 = 0
  var format: PCMFormat?, blocksize: UInt32 = 0, assignment = FLAC__CHANNEL_ASSIGNMENT_INDEPENDENT
  var seekMetadata: [(MetadataBlock, Bool)] = []
  var seekTarget: UInt64?
  var seekOriginLink = 0
  var bufferedSeekEnd = false
  fileprivate var linkEndInBitReader: Bool {
    // The release bitreader requests at most 65,536 bits of native packet data.
    var available = 8192
    for event in events {
      switch event {
      case .endLink: return true
      case .frame(let frame):
        available -= frame.encodedByteCount
        if available < 0 { return false }
      default: break
      }
    }
    return false
  }
  func reset() {
    events.removeAll()
    seekMetadata.removeAll()
    sample = 0
    total = 0
    checksum = PCMChecksum()
    checksumEnabled = md5
    expectedMD5 = md5 ? Array(repeating: 0, count: 16) : nil
    eof = false
    readAborted = false
    valid = true
    seekTarget = nil
    bufferedSeekEnd = false
    linkLengths.removeAll()
    position = 0
    bytesRead = 0
    stream = FLACDecoder(
      verifyMD5: false, verifyStreamInfo: false, inspectSubframes: true, recoverErrors: true,
      serialNumber: chained ? nil : serial,
      onRecovery: { [unowned self] in self.events.append(.recovery($0)) },
      onLinkEnd: { [unowned self] in self.events.append(.endLink($0)) },
      onMetadata: { [unowned self] header in
        let blocks: [MetadataBlock] = [.streamInfo(header.streamInfo)] + header.blocks
        for (i, b) in blocks.enumerated() {
          self.events.append(.metadata(b, i == blocks.count - 1, header.leadingTag.count))
        }
      }
    ) { [unowned self] frame in self.events.append(.frame(frame)) }
    state = FLAC__STREAM_DECODER_SEARCH_FOR_METADATA
  }
  deinit { if let file, file != flacSwiftStandardInput() { fclose(file) } }
}
func decoderState(_ p: ConstDecoder) -> DecoderState {
  Unmanaged<DecoderState>.fromOpaque(UnsafeRawPointer(p.pointee.private_)).takeUnretainedValue()
}
@_cdecl("FLAC__stream_decoder_new")
public func decoderNew() -> DecoderPointer {
  let p = DecoderPointer.allocate(capacity: 1)
  p.initialize(to: FLAC__StreamDecoder())
  p.pointee.private_ = OpaquePointer(Unmanaged.passRetained(DecoderState()).toOpaque())
  return p
}
@_cdecl("FLAC__stream_decoder_delete")
public func decoderDelete(_ p: DecoderPointer?) {
  guard let p else { return }
  Unmanaged<DecoderState>.fromOpaque(UnsafeRawPointer(p.pointee.private_)).release()
  p.deinitialize(count: 1)
  p.deallocate()
}
@_cdecl("FLAC__stream_decoder_finish")
public func decoderFinish(_ p: DecoderPointer) -> Int32 {
  let s = decoderState(p)
  guard s.state != FLAC__STREAM_DECODER_UNINITIALIZED else { return 1 }
  let valid = s.valid && s.checksumMatches
  // Releasing the old state closes owned files and drops all client callbacks.
  let old = Unmanaged<DecoderState>.fromOpaque(UnsafeRawPointer(p.pointee.private_))
  p.pointee.private_ = OpaquePointer(Unmanaged.passRetained(DecoderState()).toOpaque())
  old.release()
  return valid ? 1 : 0
}

private func nextEvent(_ p: DecoderPointer) throws -> DecodeEvent? {
  let s = decoderState(p)
  guard let codec = s.stream else { throw FLACError.finished }
  while s.events.isEmpty && !s.eof {
    if s.readAborted { throw DecoderIOFailure.read }
    var bytes = [UInt8](repeating: 0, count: 32768)
    var n = bytes.count
    if let file = s.file {
      n = bytes.withUnsafeMutableBytes { fread($0.baseAddress, 1, $0.count, file) }
      s.readAborted = ferror(file) != 0
      s.eof = !s.readAborted && n == 0
    } else if let read = s.read {
      let status = bytes.withUnsafeMutableBufferPointer { read(p, $0.baseAddress, &n, s.client) }
      if status == FLAC__STREAM_DECODER_READ_STATUS_END_OF_STREAM {
        s.eof = true
      } else if status != FLAC__STREAM_DECODER_READ_STATUS_CONTINUE || n == 0 {
        s.readAborted = true
        n = 0
      }
    } else {
      throw FLACError.invalid("missing reader")
    }
    guard (0...bytes.count).contains(n) else { throw FLACError.invalid("read length") }
    if n > 0 {
      s.bytesRead += UInt64(n)
      try codec.feed(Array(bytes.prefix(n)))
    }
    if s.readAborted {
      try codec.drainCompleteFrames()
    } else if s.eof {
      try codec.finish()
    }
  }
  return s.events.isEmpty ? nil : s.events.removeFirst()
}
private func deliverMetadata(_ block: MetadataBlock, last: Bool, decoder p: DecoderPointer) throws {
  let s = decoderState(p)
  var respond = s.filter.contains(UInt32(block.type))
  if case .application(let id, _) = block { respond = s.applicationFilter[id] ?? respond }
  if respond, let callback = s.meta {
    let object = try nativeBlock(block, last: last)
    defer { deleteMetadata(object) }
    callback(p, object, s.client)
  }
}
private func dispatch(_ event: DecodeEvent, _ p: DecoderPointer, skip: Bool) throws {
  let s = decoderState(p)
  switch event {
  case .recovery(let issue):
    let status: FLAC__StreamDecoderErrorStatus
    switch issue {
    case .lostSync: status = FLAC__STREAM_DECODER_ERROR_STATUS_LOST_SYNC
    case .badHeader: status = FLAC__STREAM_DECODER_ERROR_STATUS_BAD_HEADER
    case .frameChecksum: status = FLAC__STREAM_DECODER_ERROR_STATUS_FRAME_CRC_MISMATCH
    case .unparseableStream: status = FLAC__STREAM_DECODER_ERROR_STATUS_UNPARSEABLE_STREAM
    case .missingFrame: status = FLAC__STREAM_DECODER_ERROR_STATUS_MISSING_FRAME
    }
    s.onError?(p, status, s.client)
  case .endLink(let samples):
    s.seekMetadata.removeAll()
    if let target = s.seekTarget, target >= samples && s.chained { s.seekTarget = target - samples }
    s.linkLengths.append(samples)
    if s.bufferedSeekEnd {
      s.bufferedSeekEnd = false
      s.state = FLAC__STREAM_DECODER_END_OF_STREAM
    } else if s.chained, let next = try nextEvent(p) {
      s.events.insert(next, at: 0)
      s.state = FLAC__STREAM_DECODER_END_OF_LINK
    } else {
      if s.chained { s.indexedLengths = s.linkLengths }
      s.state = FLAC__STREAM_DECODER_END_OF_STREAM
    }
  case .metadata(let block, let last, let prefixSize):
    if case .streamInfo(let info) = block {
      s.sample = 0
      s.checksum = PCMChecksum()
      s.expectedMD5 = s.checksumEnabled && info.md5.contains(where: { $0 != 0 }) ? info.md5 : nil
      s.position = UInt64(prefixSize) + 4
      s.total = info.totalSamples
    }
    s.position += UInt64(try block.payload().count + 4)
    s.state = FLAC__STREAM_DECODER_READ_METADATA
    if s.seekTarget == nil {
      try deliverMetadata(block, last: last, decoder: p)
    } else if s.chained {
      s.seekMetadata.append((block, last))
    }
    if last { s.state = FLAC__STREAM_DECODER_SEARCH_FOR_FRAME_SYNC }
  case .frame(let pcm):
    if s.state == FLAC__STREAM_DECODER_SEARCH_FOR_METADATA {
      // The first event can be a frame when the stream has no STREAMINFO signature.
      s.expectedMD5 = nil
      s.sample = pcm.firstSampleNumber
    }
    if let offset = pcm.encodedByteOffset {
      s.position = offset + UInt64(pcm.encodedByteCount)
    } else if !s.ogg {
      // The next good frame has already been read when libFLAC delivers gap-filling silence.
      for case .frame(let next) in s.events {
        if let offset = next.encodedByteOffset {
          s.position = offset + UInt64(next.encodedByteCount)
          break
        }
      }
    }
    var start = 0
    if let target = s.seekTarget {
      if target >= s.sample + UInt64(pcm.sampleCount) {
        s.sample += UInt64(pcm.sampleCount)
        return
      }
      start = Int(target - s.sample)
      s.seekTarget = nil
      if s.chained {
        if s.seekOriginLink != s.linkLengths.count {
          s.state = FLAC__STREAM_DECODER_READ_METADATA
          for (block, last) in s.seekMetadata { try deliverMetadata(block, last: last, decoder: p) }
        }
        // libFLAC confines a seek read that has already buffered the EOS packet to that link.
        s.bufferedSeekEnd = s.linkEndInBitReader
      }
      s.seekMetadata.removeAll()
    }
    s.format = pcm.format
    s.blocksize = UInt32(pcm.sampleCount)
    s.assignment = FLAC__ChannelAssignment(rawValue: UInt32(max(0, pcm.channelAssignment - 7)))
    s.state = FLAC__STREAM_DECODER_READ_FRAME
    if !skip, let write = s.write {
      if s.expectedMD5 != nil { s.checksum.append(pcm.samples, depth: pcm.format.bitsPerSample) }
      var frame = FLAC__Frame()
      let delivered = pcm.sampleCount - start
      frame.header.blocksize = UInt32(delivered)
      frame.header.channels = UInt32(pcm.format.channels)
      frame.header.bits_per_sample = UInt32(pcm.format.bitsPerSample)
      frame.header.sample_rate = UInt32(pcm.format.sampleRate)
      frame.header.channel_assignment = s.assignment
      frame.header.number_type = FLAC__FRAME_NUMBER_TYPE_SAMPLE_NUMBER
      frame.header.number.sample_number = pcm.firstSampleNumber + UInt64(start)
      let storage = FrameCallbackStorage()
      storage.populate(&frame, from: pcm)
      defer { withExtendedLifetime(storage) {} }
      let planar = pcm.channels.flatMap { $0.dropFirst(start) }
      let result = planar.withUnsafeBufferPointer { data in
        let pointers: [UnsafePointer<Int32>?] = (0..<pcm.format.channels).map {
          data.baseAddress! + $0 * delivered
        }
        return pointers.withUnsafeBufferPointer { write(p, &frame, $0.baseAddress, s.client) }
      }
      guard result == FLAC__STREAM_DECODER_WRITE_STATUS_CONTINUE else {
        throw DecoderIOFailure.write
      }
    }
    s.sample += UInt64(pcm.sampleCount)
    s.state = FLAC__STREAM_DECODER_SEARCH_FOR_FRAME_SYNC
  }
}

private func process(
  _ p: DecoderPointer, metadataOnly: Bool = false, single: Bool = false, skip: Bool = false,
  linkOnly: Bool = false
) -> Int32 {
  let s = decoderState(p)
  guard s.stream != nil else { return 0 }
  do {
    repeat {
      if s.state == FLAC__STREAM_DECODER_SEEK_ERROR { return 0 }
      if s.state == FLAC__STREAM_DECODER_END_OF_STREAM || s.state == FLAC__STREAM_DECODER_ABORTED { return 1 }
      if s.state == FLAC__STREAM_DECODER_END_OF_LINK {
        if linkOnly || single { return 1 }
        _ = decoderFinishLink(p)
      }
      if metadataOnly && (s.state == FLAC__STREAM_DECODER_SEARCH_FOR_FRAME_SYNC || s.state == FLAC__STREAM_DECODER_READ_FRAME) {
        return 1
      }
      guard let event = try nextEvent(p) else {
        if s.chained && !s.linkLengths.isEmpty { s.indexedLengths = s.linkLengths }
        s.state = FLAC__STREAM_DECODER_END_OF_STREAM
        return 1
      }
      if metadataOnly, case .frame(let pcm) = event {
        // A headerless stream ends the metadata phase just after its first sync word.
        s.events.insert(event, at: 0)
        s.sample = pcm.firstSampleNumber
        s.expectedMD5 = nil
        s.position = (pcm.encodedByteOffset ?? s.position) + 2
        s.state = FLAC__STREAM_DECODER_READ_FRAME
        return 1
      }
      try dispatch(event, p, skip: skip)
    } while !single
    return 1
  } catch let failure as DecoderIOFailure {
    let betweenFrames = s.state == FLAC__STREAM_DECODER_SEARCH_FOR_FRAME_SYNC && s.bytesRead == s.position
    s.state = FLAC__STREAM_DECODER_ABORTED
    return failure == .read && betweenFrames ? 1 : 0
  } catch {
    s.valid = false
    s.state = FLAC__STREAM_DECODER_ABORTED
    s.onError?(p, FLAC__STREAM_DECODER_ERROR_STATUS_UNPARSEABLE_STREAM, s.client)
    return 0
  }
}

@_cdecl("FLAC__stream_decoder_process_single")
public func decoderSingle(_ p: DecoderPointer) -> Int32 { process(p, single: true) }
@_cdecl("FLAC__stream_decoder_skip_single_frame")
public func decoderSkip(_ p: DecoderPointer) -> Int32 {
  let state = decoderState(p).state
  guard state != FLAC__STREAM_DECODER_SEARCH_FOR_METADATA && state != FLAC__STREAM_DECODER_READ_METADATA else { return 0 }
  return process(p, single: true, skip: true)
}
@_cdecl("FLAC__stream_decoder_process_until_end_of_metadata")
public func decoderMetadata(_ p: DecoderPointer) -> Int32 { process(p, metadataOnly: true) }
@_cdecl("FLAC__stream_decoder_process_until_end_of_stream")
public func decoderAll(_ p: DecoderPointer) -> Int32 { process(p) }
@_cdecl("FLAC__stream_decoder_reset")
public func decoderReset(_ p: DecoderPointer) -> Int32 {
  let s = decoderState(p)
  guard s.stream != nil else { return 0 }
  if let file = s.file {
    guard fseeko(file, 0, SEEK_SET) == 0 else { return 0 }
  } else if let seek = s.seek {
    guard seek(p, 0, s.client) != FLAC__STREAM_DECODER_SEEK_STATUS_ERROR else { return 0 }
  }
  s.reset()
  return 1
}
@_cdecl("FLAC__stream_decoder_seek_absolute")
public func decoderSeek(_ p: DecoderPointer, _ target: UInt64) -> Int32 {
  let s = decoderState(p)
  switch s.state {
  case FLAC__STREAM_DECODER_SEARCH_FOR_METADATA, FLAC__STREAM_DECODER_READ_METADATA,
    FLAC__STREAM_DECODER_SEARCH_FOR_FRAME_SYNC, FLAC__STREAM_DECODER_READ_FRAME,
    FLAC__STREAM_DECODER_END_OF_STREAM: break
  default: return 0
  }
  guard s.file != nil || s.seek != nil else { return 0 }
  if !s.chained && s.total > 0 && target >= s.total { return 0 }
  s.checksumEnabled = false
  s.expectedMD5 = nil
  if let length = s.length {
    var size: UInt64 = 0
    guard length(p, &size, s.client) == FLAC__STREAM_DECODER_LENGTH_STATUS_OK else { return 0 }
  }
  if !s.chained && (s.state == FLAC__STREAM_DECODER_SEARCH_FOR_METADATA || s.state == FLAC__STREAM_DECODER_READ_METADATA) {
    s.seekTarget = target
    let processed = decoderMetadata(p)
    s.seekTarget = nil
    guard processed == 1, s.total == 0 || target < s.total else { return 0 }
  }
  if let file = s.file {
    guard fseeko(file, 0, SEEK_SET) == 0 else { return 0 }
  } else if s.seek?(p, 0, s.client) != FLAC__STREAM_DECODER_SEEK_STATUS_OK {
    s.state = FLAC__STREAM_DECODER_SEEK_ERROR
    return 0
  }
  let atEnd = s.state == FLAC__STREAM_DECODER_END_OF_STREAM || s.state == FLAC__STREAM_DECODER_END_OF_LINK
  let originLink = max(0, s.linkLengths.count - (atEnd ? 1 : 0))
  s.reset()
  s.seekOriginLink = originLink
  s.checksumEnabled = false
  s.expectedMD5 = nil
  s.seekTarget = target
  while s.seekTarget != nil {
    if s.state == FLAC__STREAM_DECODER_END_OF_LINK { _ = decoderFinishLink(p) }
    guard s.state != FLAC__STREAM_DECODER_END_OF_STREAM, decoderSingle(p) == 1,
      !s.eof || !s.events.isEmpty || s.seekTarget == nil
    else {
      s.seekTarget = nil
      s.state = FLAC__STREAM_DECODER_SEEK_ERROR
      return 0
    }
  }
  return 1
}
func startDecoder(
  _ p: DecoderPointer, _ file: UnsafeMutablePointer<FILE>?,
  _ read: FLAC__StreamDecoderReadCallback?,
  _ seek: FLAC__StreamDecoderSeekCallback?, _ write: FLAC__StreamDecoderWriteCallback?,
  _ meta: FLAC__StreamDecoderMetadataCallback?, _ onError: FLAC__StreamDecoderErrorCallback?,
  _ client: UnsafeMutableRawPointer?
) -> FLAC__StreamDecoderInitStatus {
  let s = decoderState(p)
  guard s.stream == nil else { return FLAC__STREAM_DECODER_INIT_STATUS_ALREADY_INITIALIZED }
  guard file != nil || read != nil, write != nil, onError != nil else {
    return FLAC__STREAM_DECODER_INIT_STATUS_INVALID_CALLBACKS
  }
  s.indexedLengths = []
  s.file = file
  s.read = read
  s.seek = seek
  s.write = write
  s.meta = meta
  s.onError = onError
  s.client = client
  s.reset()
  return FLAC__STREAM_DECODER_INIT_STATUS_OK
}

@_cdecl("FLAC__stream_decoder_process_until_end_of_link")
public func decoderLink(_ p: DecoderPointer) -> Int32 { process(p, linkOnly: true) }
@_cdecl("FLAC__stream_decoder_skip_single_link")
public func decoderSkipLink(_ p: DecoderPointer) -> Int32 {
  let s = decoderState(p)
  guard s.ogg && s.stream != nil else { return 0 }
  s.expectedMD5 = nil
  do {
    while let event = try nextEvent(p) {
      if case .endLink(let count) = event {
        s.linkLengths.append(count)
        if let first = try nextEvent(p) {
          s.events.insert(first, at: 0)
          s.state = FLAC__STREAM_DECODER_SEARCH_FOR_METADATA
        } else {
          s.indexedLengths = s.linkLengths
          s.state = FLAC__STREAM_DECODER_END_OF_STREAM
        }
        return 1
      }
    }
    s.indexedLengths = s.linkLengths
    s.state = FLAC__STREAM_DECODER_END_OF_STREAM
    return 1
  } catch {
    s.valid = false
    s.state = FLAC__STREAM_DECODER_ABORTED
    return 0
  }
}
@_cdecl("FLAC__stream_decoder_finish_link")
public func decoderFinishLink(_ p: DecoderPointer) -> Int32 {
  let s = decoderState(p)
  guard s.state == FLAC__STREAM_DECODER_END_OF_LINK else { return 0 }
  let valid = s.valid && s.checksumMatches
  s.expectedMD5 = nil
  s.checksumEnabled = s.md5
  s.state = FLAC__STREAM_DECODER_SEARCH_FOR_METADATA
  return valid ? 1 : 0
}
@_cdecl("FLAC__stream_decoder_flush")
public func decoderFlush(_ p: DecoderPointer) -> Int32 {
  let s = decoderState(p)
  guard s.stream != nil else { return 0 }
  s.readAborted = false
  s.expectedMD5 = nil
  s.checksumEnabled = false
  // Bytes accepted by the demuxer may contain the following packet header. Keep
  // its logical stream and discard PCM that the consumer has not received.
  for event in s.events {
    if case .frame(let pcm) = event {
      s.sample += UInt64(pcm.sampleCount)
      if let offset = pcm.encodedByteOffset { s.position = offset + UInt64(pcm.encodedByteCount) }
    }
  }
  s.events.removeAll()
  s.state = FLAC__STREAM_DECODER_SEARCH_FOR_FRAME_SYNC
  return 1
}
@_cdecl("FLAC__stream_decoder_get_decode_position")
public func decoderPosition(_ p: ConstDecoder, _ value: UnsafeMutablePointer<UInt64>?) -> Int32 {
  let s = decoderState(p)
  guard s.stream != nil, !s.ogg, let value, s.bytesRead >= s.position else { return 0 }
  var current: UInt64 = 0
  if let file = s.file {
    let offset = ftello(file)
    guard offset >= 0 else { return 0 }
    current = UInt64(offset)
  } else {
    guard let tell = s.tell, tell(p, &current, s.client) == FLAC__STREAM_DECODER_TELL_STATUS_OK else { return 0 }
  }
  let buffered = s.bytesRead - s.position
  guard current >= buffered else { return 0 }
  value.pointee = current - buffered
  return 1
}
@_cdecl("FLAC__stream_decoder_set_ogg_serial_number")
public func decoderSerial(_ p: DecoderPointer, _ serial: Int) -> Int32 {
  let s = decoderState(p)
  guard s.stream == nil else { return 0 }
  s.serial = UInt32(truncatingIfNeeded: serial)
  return 1
}
@_cdecl("FLAC__stream_decoder_get_client_data")
public func decoderClient(_ p: DecoderPointer) -> UnsafeRawPointer? {
  decoderState(p).client.map { UnsafeRawPointer($0) }
}
@_cdecl("FLAC__stream_decoder_get_link_lengths")
public func decoderLengths(
  _ p: DecoderPointer, _ out: UnsafeMutablePointer<UnsafeMutablePointer<UInt64>?>?
) -> Int32 {
  let s = decoderState(p)
  guard s.ogg, s.chained, s.stream != nil else {
    return FLAC__STREAM_DECODER_GET_LINK_LENGTHS_INVALID
  }
  let known =
    s.indexedLengths.isEmpty && s.eof && s.events.isEmpty ? s.linkLengths : s.indexedLengths
  guard !known.isEmpty else { return FLAC__STREAM_DECODER_GET_LINK_LENGTHS_NOT_INDEXED }
  if let out {
    guard let raw = calloc(known.count, 8) else {
      return FLAC__STREAM_DECODER_GET_LINK_LENGTHS_INVALID
    }
    let lengths = raw.assumingMemoryBound(to: UInt64.self)
    known.withUnsafeBufferPointer { lengths.update(from: $0.baseAddress!, count: $0.count) }
    out.pointee = lengths
  }
  return Int32(known.count)
}
@_cdecl("FLAC__stream_decoder_find_total_samples")
public func decoderFindTotal(_ p: DecoderPointer) -> UInt64 {
  let s = decoderState(p)
  guard s.stream != nil else { return 0 }
  let file = s.file
  var original: UInt64 = 0
  if let file {
    let pos = ftello(file)
    guard pos >= 0, fseeko(file, 0, SEEK_SET) == 0 else { return 0 }
    original = UInt64(pos)
  } else {
    guard let tell = s.tell, tell(p, &original, s.client) == FLAC__STREAM_DECODER_TELL_STATUS_OK,
      let seek = s.seek, seek(p, 0, s.client) == FLAC__STREAM_DECODER_SEEK_STATUS_OK
    else { return 0 }
  }
  defer {
    if let file {
      _ = fseeko(file, off_t(original), SEEK_SET)
    } else {
      _ = s.seek?(p, original, s.client)
    }
  }
  var lengths: [UInt64] = []
  var total: UInt64 = 0
  enum Scan: Error { case done }
  let index = FLACDecoder(
    verifyMD5: false,
    onLinkEnd: { count in
      lengths.append(count)
      if !s.chained { throw Scan.done }
    }
  ) { frame in total += UInt64(frame.sampleCount) }
  var bytes = [UInt8](repeating: 0, count: 65536)
  do {
    while true {
      var n = bytes.count
      if let file {
        n = bytes.withUnsafeMutableBytes { fread($0.baseAddress, 1, $0.count, file) }
        if ferror(file) != 0 { return 0 }
      } else if let read = s.read {
        let status = bytes.withUnsafeMutableBufferPointer { read(p, $0.baseAddress, &n, s.client) }
        if status == FLAC__STREAM_DECODER_READ_STATUS_END_OF_STREAM { break }
        guard status == FLAC__STREAM_DECODER_READ_STATUS_CONTINUE && n > 0 else { return 0 }
      } else {
        return 0
      }
      guard n <= bytes.count && n >= 0 else { return 0 }
      if n == 0 { break }
      try index.feed(Array(bytes.prefix(n)))
    }
    try index.finish()
  } catch Scan.done {} catch { return 0 }
  s.indexedLengths = lengths
  return total
}
private func setApplication(_ p: DecoderPointer, _ raw: UnsafePointer<UInt8>?, respond: Bool)
  -> Int32
{
  let s = decoderState(p)
  guard s.stream == nil, let raw else { return 0 }
  let id = UnsafeBufferPointer(start: raw, count: 4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
  s.applicationFilter[id] = respond
  return 1
}
@_cdecl("FLAC__stream_decoder_set_metadata_respond_application")
public func decoderRespond(_ p: DecoderPointer, _ id: UnsafePointer<UInt8>?) -> Int32 {
  setApplication(p, id, respond: true)
}
@_cdecl("FLAC__stream_decoder_set_metadata_ignore_application")
public func decoderIgnore(_ p: DecoderPointer, _ id: UnsafePointer<UInt8>?) -> Int32 {
  setApplication(p, id, respond: false)
}
