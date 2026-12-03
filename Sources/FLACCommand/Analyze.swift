import FLAC
import Foundation

extension Command {
  func analyze(_ path: String) throws -> String {
    let file =
      path == "-"
      ? FileHandle.standardInput : try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
    defer { if path != "-" { try? file.close() } }
    let stem = (path as NSString).deletingPathExtension
    let dest =
      stdout
      ? "-"
      : output
        ?? (path == "-"
          ? "-" : (outputPrefix.map { $0 + (stem as NSString).lastPathComponent } ?? stem) + ".ana")
    var total = ResidualHistogram()
    var number = 0
    var offset = 0
    var isOgg = false
    try withOutput(dest) { sink, _ in
      let decoder = FLACDecoder(
        inspectSubframes: true, serialNumber: decodeSerial, followLinks: followLinks,
        onMetadata: { offset = $0.audioOffset }
      ) { frame in
        let assignment = ["INDEPENDENT", "LEFT_SIDE", "RIGHT_SIDE", "MID_SIDE"][
          max(0, frame.channelAssignment - 7)]
        let position =
          isOgg ? "offset=?\tbits=?" : "offset=\(offset)\tbits=\(frame.encodedByteCount*8)"
        var text =
          "frame=\(number)\t\(position)\tblocksize=\(frame.sampleCount)\tsample_rate=\(frame.format.sampleRate)\tchannels=\(frame.format.channels)\tchannel_assignment=\(assignment)\n"
        for (i, sub) in frame.subframes.enumerated() {
          text += "\tsubframe=\(i)\twasted_bits=\(sub.wastedBits)\ttype="
          switch sub.coding {
          case .constant: text += "CONSTANT\tvalue=\(sub.values[0])\n"
          case .verbatim: text += "VERBATIM\n"
          case .fixed, .lpc:
            text += (sub.coding == .lpc ? "LPC" : "FIXED") + "\torder=\(sub.values.count)"
            if sub.coding == .lpc {
              text += "\tqlp_coeff_precision=\(sub.precision)\tquantization_level=\(sub.shift)"
            }
            text +=
              "\tresidual_type=" + (sub.riceMethod == 0 ? "RICE" : "RICE2")
              + "\tpartition_order=\(sub.partitionOrder)\n"
            for (i, c) in sub.coefficients.enumerated() { text += "\t\tqlp_coeff[\(i)]=\(c)\n" }
            for (i, sample) in sub.values.enumerated() { text += "\t\twarmup[\(i)]=\(sample)\n" }
            for (i, param) in sub.riceParameters.enumerated() {
              let value =
                param == (sub.riceMethod == 0 ? 15 : 31)
                ? "ESCAPE, raw_bits=\(sub.rawBits[i])" : String(param)
              text += "\t\tparameter[\(i)]=\(value)\n"
            }
            if residualPlot {
              var histogram = ResidualHistogram()
              for sample in sub.residual { histogram.add(sample) }
              total.merge(histogram)
              try histogram.write(to: String(format: "f%06d.s%d.gp", number, i))
            }
            if residualText {
              for (i, sample) in sub.residual.enumerated() {
                text += "\t\tresidual[\(i)]=\(sample)\n"
              }
            }
          }
        }
        try sink.write(contentsOf: Data(text.utf8))
        number += 1
        offset += frame.encodedByteCount
      }
      var first = true
      while let chunk = try file.read(upToCount: 65536), !chunk.isEmpty {
        if first {
          isOgg = chunk.starts(with: "OggS".utf8)
          first = false
        }
        try decoder.feed(Array(chunk))
      }
      try decoder.finish()
      if residualPlot { try total.write(to: "all") }
    }
    return dest
  }
}
