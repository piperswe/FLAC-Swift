import FLAC
import FLACToolSupport
import Foundation

func writeGains(_ paths: [String]) throws {
  var tracks: [(URL, ReplayGain)] = []
  var album = ReplayGain()
  for path in paths {
    let file = URL(fileURLWithPath: path)
    var format: PCMFormat?
    var samples: [Int32] = []
    try FLACDecoder.decode(file: file) { frame in
      if let format, format != frame.format { throw FLACError.invalid("mixed ReplayGain format") }
      format = frame.format
      samples += frame.samples
    }
    guard let format else { throw FLACError.invalid("missing ReplayGain samples") }
    let track = try ReplayGain(audio: PCMAudio(format: format, samples: samples))
    tracks.append((file, track))
    album.combine(track)
  }
  for (file, track) in tracks {
    try FLACMetadata.edit(input: file) { header in
      guard let index = header.blocks.firstIndex(where: { $0.type == 4 }),
        case .comments(let vendor, let fields) = header.blocks[index]
      else { throw FLACError.invalid("missing comment") }
      let tags = track.tags(album: album)
      let names = Set(tags.map { $0.prefix(while: { $0 != "=" }).uppercased() })
      header.blocks[index] = .comments(
        vendor: vendor,
        fields: fields.filter {
          !names.contains($0.prefix(while: { $0 != "=" }).uppercased())
        } + tags)
      let growth = try header.encoded().count - header.audioOffset
      if let last = header.blocks.indices.last, case .padding(let padding) = header.blocks[last],
        padding >= growth
      {
        header.blocks[last] = .padding(padding - growth)
      }
    }
  }
}
