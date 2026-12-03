import Ogg

/// Selects the first matching FLAC logical stream and follows its successive links.
final class OggFLACPackets {
  private let sync = OggSync()
  private var stream: OggStreamDecoder?
  private let followLinks: Bool
  private let serial: UInt32?
  private var links = 0
  private var physicalOffset: UInt64 = 0
  private var pendingBytes = 0

  init(serial: UInt32? = nil, followLinks: Bool = true) { self.serial = serial; self.followLinks = followLinks }

  func feed(
    _ bytes: [UInt8], begin: () throws -> Void, packet: ([UInt8]) throws -> Void,
    bodySpan: ((UInt64, Int) -> Void)? = nil, pageEnd: (Int64, Bool) throws -> Void
  ) throws {
    if !followLinks && links > 0 { return }
    guard sync.append(bytes) else { throw FLACError.invalid("Ogg input") }
    pendingBytes += bytes.count
    while true {
      switch sync.nextPage() {
      case .needMoreData: return
      case .lostSync: throw FLACError.invalid("Ogg synchronization or checksum")
      case .page(let page):
        let bodyOffset = physicalOffset + UInt64(page.header.count)
        physicalOffset = bodyOffset + UInt64(page.body.count)
        pendingBytes -= page.header.count + page.body.count
        if let stream, stream.serialNumber != page.serialNumber { continue }
        if page.isBeginning {
          guard stream == nil else { throw FLACError.invalid("unexpected Ogg link start") }
          if links == 0, let serial, page.serialNumber != serial { continue }
          guard page.body.starts(with: [127, 70, 76, 65, 67]) else { continue }
          stream = OggStreamDecoder(serialNumber: page.serialNumber)
          try begin()
        }
        guard let stream else { continue }
        if let bodySpan {
          let prefix = page.isBeginning ? 9 : 0
          guard page.body.count >= prefix else { throw FLACError.invalid("Ogg FLAC mapping") }
          bodySpan(bodyOffset + UInt64(prefix), page.body.count - prefix)
        }
        guard stream.submit(page) else { throw FLACError.invalid("Ogg page") }
        packets: while true {
          switch stream.nextPacket() {
          case .gap: throw FLACError.invalid("missing Ogg packet")
          case .needMoreData: break packets
          case .packet(let next):
            if next.isBeginning {
              guard next.bytes.count == 51, next.bytes.starts(with: [127, 70, 76, 65, 67, 1, 0])
              else {
                throw FLACError.invalid("Ogg FLAC mapping")
              }
              try packet(Array(next.bytes.dropFirst(9)))
            } else {
              try packet(next.bytes)
            }
          }
        }
        try pageEnd(page.granulePosition, page.isEnd)
        if page.isEnd {
          self.stream = nil
          links += 1
          if !followLinks { pendingBytes = 0; return }
        }
      }
    }
  }

  /// The reference writes no EOS page when there are no audio packets.
  func finish(acceptEmptyLink: () throws -> Bool) throws -> Bool {
    guard pendingBytes == 0 else { throw FLACError.truncated }
    if stream != nil {
      guard try acceptEmptyLink() else { throw FLACError.truncated }
      return true
    }
    guard links > 0 else { throw FLACError.truncated }
    return false
  }
}
