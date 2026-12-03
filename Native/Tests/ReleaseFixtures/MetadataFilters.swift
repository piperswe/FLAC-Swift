// Shared cases from the C and C++ release decoder suites.
import CFLAC
import FLAC
import Foundation

public enum ReleaseMetadataRule {
  case all(Bool)
  case type(FLAC__MetadataType, Bool)
  case application(String, Bool)
}

extension ReleaseFixtures {
  public static var metadataFilters: [(rules: [ReleaseMetadataRule], wanted: Set<String>)] {
    let app = FLAC__METADATA_TYPE_APPLICATION
    let comment = FLAC__METADATA_TYPE_VORBIS_COMMENT
    let all: Set<String> = ["S", "P", "T", "This", "Here", "V", "C", "I", "U"]
    return [
      ([.all(true)], all), ([.all(false)], []),
      ([.all(true), .type(comment, false)], all.subtracting(["V"])),
      ([.all(true), .type(app, false)], all.subtracting(["This", "Here"])),
      ([.all(true), .application("This", false)], all.subtracting(["This"])),
      (
        [.all(true), .application("This", false), .application("Here", false)],
        all.subtracting(["This", "Here"])
      ),
      ([.all(false), .type(comment, true)], ["V"]),
      ([.all(false), .type(app, true)], ["This", "Here"]),
      ([.all(false), .application("This", true)], ["This"]),
      ([.all(false), .application("This", true), .application("Here", true)], ["This", "Here"]),
      ([.all(true), .type(app, false), .application("This", true)], all.subtracting(["Here"])),
      ([.all(false), .type(app, true), .application("This", false)], ["Here"]),
    ]
  }

  public static func serialized(_ file: URL, _ wanted: Set<String>) throws -> [[UInt8]] {
    let header = try FLACMetadata(file: file)
    let blocks: [MetadataBlock] = [.streamInfo(header.streamInfo)] + header.blocks
    return try blocks.enumerated().compactMap { index, block in
      let bytes = try block.serialized(last: index == blocks.count - 1)
      let label: String
      switch block.type {
      case 0: label = "S"
      case 1: label = "P"
      case 2: label = String(decoding: bytes[4..<8], as: UTF8.self)
      case 3: label = "T"
      case 4: label = "V"
      case 5: label = "C"
      case 6: label = "I"
      default: label = "U"
      }
      return wanted.contains(label) ? bytes : nil
    }
  }
}
