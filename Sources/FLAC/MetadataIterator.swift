import Foundation

/// File-backed metadata iterator. Successful mutations are visible immediately.
public final class FLACMetadataIterator {
  private let file: URL
  private var header: FLACMetadata
  public private(set) var index = 0
  public var current: MetadataBlock {
    index == 0 ? .streamInfo(header.streamInfo) : header.blocks[index - 1]
  }
  public var isLast: Bool { index == header.blocks.count }

  /// Byte offset of the current metadata block header in the native stream.
  public func blockOffset() throws -> Int {
    guard index > 0 else { return header.leadingTag.count + 4 }
    return try header.blocks.prefix(index - 1).reduce(header.leadingTag.count + 42) { try $0 + 4 + $1.payload().count }
  }

  public init(file: URL) throws {
    self.file = file
    let input = try FileHandle(forReadingFrom: file)
    defer { try? input.close() }
    header = try FLACMetadata(Array(FLACMetadata.readHeader(input)))
  }
  @discardableResult public func next() -> Bool {
    guard !isLast else { return false }
    index += 1
    return true
  }
  @discardableResult public func previous() -> Bool {
    guard index > 0 else { return false }
    index -= 1
    return true
  }

  private func change(_ operation: (inout FLACMetadata) throws -> Void) throws {
    var next: FLACMetadata?
    try FLACMetadata.edit(input: file) { onDisk in
      guard header.streamInfo == onDisk.streamInfo, header.blocks == onDisk.blocks else {
        throw FLACError.invalid("metadata changed since iterator read")
      }
      try operation(&onDisk)
      next = onDisk
    }
    if let next { header = next }
  }

  private func adjust(_ blocks: inout [MetadataBlock], following: Int, growth: Int) {
    if growth <= -4 {
      blocks.insert(.padding(-growth - 4), at: following)
      return
    }
    guard growth > 0, blocks.indices.contains(following),
      case .padding(let size) = blocks[following]
    else { return }
    if size >= growth {
      blocks[following] = .padding(size - growth)
    } else if size + 4 == growth {
      blocks.remove(at: following)
    }
  }

  public func replace(with block: MetadataBlock, usePadding: Bool = true) throws {
    if case .streamInfo(let info) = block, index == 0 {
      try change { $0.streamInfo = info }
      return
    }
    guard index > 0, block.type != 0 else { throw FLACError.invalid("STREAMINFO position") }
    let growth = try block.payload().count - current.payload().count
    try change {
      $0.blocks[index - 1] = block
      if usePadding { adjust(&$0.blocks, following: index, growth: growth) }
    }
  }

  public func insertAfter(_ block: MetadataBlock, usePadding: Bool = true) throws {
    guard block.type != 0 else { throw FLACError.invalid("duplicate STREAMINFO") }
    try change {
      if usePadding { try adjust(&$0.blocks, following: index, growth: block.payload().count + 4) }
      $0.blocks.insert(block, at: index)
    }
    index += 1
  }

  public func remove(replaceWithPadding: Bool = false) throws {
    guard index > 0 else { throw FLACError.invalid("cannot delete STREAMINFO") }
    try change {
      if replaceWithPadding {
        $0.blocks[index - 1] = try .padding(current.payload().count)
      } else {
        $0.blocks.remove(at: index - 1)
      }
    }
    index -= 1
  }
}
