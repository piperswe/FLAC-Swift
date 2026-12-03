// Residual analysis from FLAC 1.5.0 src/flac/analyze.c. See COPYING.GPL.
import Foundation

struct ResidualHistogram {
  private var counts: [Int32: Int] = [:]
  private var order: [Int32] = []
  private var count = 0, peak = 0
  private var sum = 0.0, squares = 0.0

  mutating func add(_ value: Int32, occurrences: Int = 1) {
    if counts[value] == nil { order.append(value) }
    counts[value, default: 0] += occurrences
    peak = max(peak, counts[value]!)
    count += occurrences
    let contribution = Double(value) * Double(occurrences)
    sum += contribution
    squares += contribution * Double(value)
  }

  mutating func merge(_ other: Self) {
    for value in other.order { add(value, occurrences: other.counts[value]!) }
  }

  func write(to file: String) throws {
    guard count != 0 else { return }
    let mean = sum / Double(count)
    let deviation = sqrt((squares - sum * sum / Double(count)) / Double(count))
    var text = "plot '-' title 'PDF', '-' title 'mean' with impulses"
    for n in 1...6 { text += ", '-' title '\(n)-stddev' with histeps" }
    text += "\n"
    for value in order { text += "\(value) \(counts[value]!)\n" }
    text += String(format: "e\n%f %f\ne\n", mean, Double(peak))
    let heights = [0.8, 0.7, 0.6, 0.5, 0.4, 0.3]
    for (index, height) in heights.enumerated() {
      let dx = Double(index + 1) * deviation
      let y = Double(peak) * height
      text += String(format: "%f %f\n%f %f\ne\n", mean - dx, y, mean + dx, y)
    }
    text += "pause -1 'waiting...'\n"
    try Data(text.utf8).write(to: URL(fileURLWithPath: file), options: .atomic)
  }
}
