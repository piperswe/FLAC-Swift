import Foundation

enum SeekableInput {
  case memory([UInt8])
  case positioned(length: UInt64, read: (UInt64, Int) throws -> [UInt8])

  var length: UInt64 {
    switch self {
    case .memory(let bytes): return UInt64(bytes.count)
    case .positioned(let length, _): return length
    }
  }

  func read(at offset: UInt64, count: Int) throws -> [UInt8] {
    guard offset <= length, UInt64(count) <= length - offset else { throw FLACError.truncated }
    switch self {
    case .memory(let bytes):
      return Array(bytes[Int(offset)..<(Int(offset) + count)])
    case .positioned(_, let read):
      var result: [UInt8] = []
      while result.count < count {
        let needed = count - result.count
        let chunk = try read(offset + UInt64(result.count), needed)
        guard !chunk.isEmpty else { throw FLACError.truncated }
        guard chunk.count <= needed else {
          throw FLACError.invalid("oversized input callback result")
        }
        if chunk.count == count { return chunk }
        result += chunk
      }
      return result
    }
  }

  func metadata() throws -> FLACMetadata {
    if case .memory(let bytes) = self { return try FLACMetadata(bytes) }
    var position: UInt64 = 0
    let header = try FLACMetadata.readHeader { count in
      let bytes = try self.read(at: position, count: count)
      position += UInt64(count)
      return Data(bytes)
    }
    return try FLACMetadata(Array(header))
  }
}

// Each span describes contiguous native FLAC bytes inside a selected Ogg page.
struct OggBodySpan {
  let logical: UInt64
  let physical: UInt64
  let count: Int
}

extension SeekableInput {
  func oggLink(spans: [OggBodySpan], length: UInt64) -> SeekableInput {
    .positioned(length: length) { offset, requested in
      var low = 0
      var high = spans.count
      while low < high {
        let mid = low + (high - low) / 2
        if spans[mid].logical + UInt64(spans[mid].count) <= offset {
          low = mid + 1
        } else {
          high = mid
        }
      }
      guard low < spans.count else { throw FLACError.truncated }
      let span = spans[low]
      let within = offset - span.logical
      return try self.read(
        at: span.physical + within, count: min(requested, span.count - Int(within)))
    }
  }
}

struct SeekableFrameCursor {
  let source: SeekableInput
  private var pending: [UInt8] = []
  private var index = 0
  private var nextOffset: UInt64

  init(_ source: SeekableInput, at offset: UInt64) {
    self.source = source
    nextOffset = offset
    if case .memory(let bytes) = source {
      pending = bytes
      index = Int(offset)
      nextOffset = source.length
    }
  }

  mutating func next(format: PCMFormat) throws -> PCMFrame? {
    while true {
      if index < pending.count {
        do {
          let frame = try decodeFrame(pending, at: index, format: format)
          index = frame.end
          return frame.pcm
        } catch FLACError.truncated where nextOffset < source.length {}
      } else if nextOffset == source.length {
        return nil
      }
      if index != 0 {
        pending.removeFirst(index)
        index = 0
      }
      let count = Int(min(UInt64(max(8192, pending.count)), source.length - nextOffset))
      pending += try source.read(at: nextOffset, count: count)
      nextOffset += UInt64(count)
    }
  }
}
