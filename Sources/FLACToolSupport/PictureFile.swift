// FLAC 1.5.0 grabbag picture specification. See COPYING.GPL.
import FLAC
import Foundation

public func readPicture(_ specification: String, load: (String) throws -> [UInt8] = readBytes)
  throws -> Picture
{
  let parts = specification.split(separator: "|", maxSplits: 4, omittingEmptySubsequences: false)
    .map(String.init)
  guard parts.count == 1 || parts.count == 5 else {
    throw FLACError.invalid("picture specification")
  }
  let full = parts.count == 5
  let file = parts.last!
  guard let type = full && !parts[0].isEmpty ? UInt32(parts[0]) : 3 else {
    throw FLACError.invalid("picture type")
  }
  var mime = full ? parts[1] : ""
  let description = full ? parts[2] : ""
  let resolution = full ? parts[3] : ""
  var width: UInt32 = 0
  var height: UInt32 = 0
  var depth: UInt32 = 0
  var colors: UInt32 = 0
  if !resolution.isEmpty {
    let dims = resolution.components(separatedBy: CharacterSet(charactersIn: "x/"))
    let n = dims.compactMap(UInt32.init)
    guard (3...4).contains(n.count), n.count == dims.count,
      resolution.filter({ $0 == "x" }).count == 2,
      !resolution.contains("/") || resolution.components(separatedBy: "/").count == 2
    else { throw FLACError.invalid("picture resolution") }
    (width, height, depth) = (n[0], n[1], n[2])
    colors = n.count == 4 ? n[3] : 0
    guard depth >= 32 || UInt64(colors) <= 1 << depth else {
      throw FLACError.invalid("picture palette")
    }
  }
  guard !file.isEmpty else { throw FLACError.invalid("missing picture file") }
  let bytes = try mime == "-->" ? Array(file.utf8) : load(file)
  func be(_ p: Int, _ n: Int) -> UInt32 { bytes[p..<p + n].reduce(0) { $0 << 8 | UInt32($1) } }
  let png = bytes.starts(with: [137, 80, 78, 71, 13, 10, 26, 10])
  let gif = bytes.starts(with: "GIF87a".utf8) || bytes.starts(with: "GIF89a".utf8)
  let jpeg = bytes.starts(with: [255, 216])
  if mime.isEmpty {
    if png {
      mime = "image/png"
    } else if gif {
      mime = "image/gif"
    } else if jpeg {
      mime = "image/jpeg"
    } else {
      throw FLACError.invalid("unknown picture format")
    }
  }
  if resolution.isEmpty {
    if mime == "image/gif", gif, bytes.count >= 14 {
      width = UInt32(bytes[6]) | UInt32(bytes[7]) << 8
      height = UInt32(bytes[8]) | UInt32(bytes[9]) << 8
      depth = 24
      colors = 1 << ((bytes[10] & 7) + 1)
    } else if mime == "image/png", png {
      var p = 8
      var palette = false
      while bytes.count - p >= 12 {
        let length = be(p, 4)
        guard length <= bytes.count - p - 12 else { throw FLACError.truncated }
        let kind = be(p + 4, 4)
        if kind == 0x4948_4452, length == 13 {
          width = be(p + 8, 4)
          height = be(p + 12, 4)
          let bits = UInt32(bytes[p + 16])
          switch bytes[p + 17] {
          case 0: depth = bits
          case 2: depth = 3 * bits
          case 3:
            depth = 24
            palette = true
          case 4: depth = 2 * bits
          case 6: depth = 4 * bits
          default: throw FLACError.invalid("PNG color type")
          }
          if !palette { break }
        } else if kind == 0x504c_5445, palette {
          colors = length / 3
          break
        }
        p += Int(length) + 12
      }
      guard !palette || colors > 0 else { throw FLACError.invalid("PNG palette") }
    } else if mime == "image/jpeg", jpeg {
      var p = 2
      while p < bytes.count {
        while p < bytes.count && bytes[p] != 255 { p += 1 }
        while p < bytes.count && bytes[p] == 255 { p += 1 }
        guard bytes.count - p >= 3 else { throw FLACError.truncated }
        let marker = bytes[p]
        p += 1
        if marker == 0xda || marker == 0xd9 { break }
        let n = Int(be(p, 2))
        guard n >= 2 && n <= bytes.count - p else { throw FLACError.invalid("JPEG segment length") }
        if (0xc0...0xcf).contains(marker) && ![0xc4, 0xc8, 0xcc].contains(marker) {
          guard n >= 8 else { throw FLACError.truncated }
          width = be(p + 5, 2)
          height = be(p + 3, 2)
          depth = UInt32(bytes[p + 2]) * UInt32(bytes[p + 7])
          break
        }
        p += n
      }
    }
    guard width > 0 && height > 0 && depth > 0 else {
      throw FLACError.invalid("missing picture dimensions")
    }
  }
  guard type != 1 || (width == 32 && height == 32 && ["image/png", "-->"].contains(mime)) else {
    throw FLACError.invalid("type 1 icon must be a 32x32 pixel PNG")
  }
  return Picture(
    type: type, mimeType: mime, description: description, width: width, height: height,
    depth: depth, colors: colors, data: bytes)
}
