// Window functions from libFLAC 1.5.0, window.c. See COPYING.Xiph.
import Foundation

enum LPCWindow: Sendable {
  case rectangle, bartlett, bartlettHann, triangle, connes, welch
  case gauss(Float)
  case cosine([Float])
  case tukey(fraction: Float, subdivisions: Int)
  case partial(fraction: Float, start: Float, end: Float, punch: Bool)

  static func parse(_ specification: String) -> [Self] {
    var windows: [Self] = []
    for token in specification.split(separator: ";") {
      let open = token.firstIndex(of: "(")
      let name = open.map { String(token[..<$0]) } ?? String(token)
      let arguments: [Substring] =
        open.flatMap { index in
          guard token.last == ")" else { return nil }
          return token[token.index(after: index)..<token.index(before: token.endIndex)].split(
            separator: "/")
        } ?? []
      switch name {
      case "rectangle": windows.append(.rectangle)
      case "bartlett": windows.append(.bartlett)
      case "bartlett_hann": windows.append(.bartlettHann)
      case "triangle": windows.append(.triangle)
      case "connes": windows.append(.connes)
      case "welch": windows.append(.welch)
      case "hann": windows.append(.cosine([0.5, -0.5]))
      case "hamming": windows.append(.cosine([0.54, -0.46]))
      case "blackman": windows.append(.cosine([0.42, -0.5, 0.08]))
      case "blackman_harris_4term_92db":
        windows.append(.cosine([0.35875, -0.48829, 0.14128, -0.01168]))
      case "kaiser_bessel": windows.append(.cosine([0.402, -0.498, 0.098, -0.001]))
      case "nuttall": windows.append(.cosine([0.3635819, -0.4891775, 0.1365995, -0.0106411]))
      case "flattop":
        windows.append(.cosine([0.21557895, -0.41663158, 0.277263158, -0.083578947, 0.006947368]))
      case "gauss":
        if let f = arguments.first.flatMap(Float.init), f > 0 && f <= 0.5 {
          windows.append(.gauss(f))
        }
      case "tukey":
        if let f = arguments.first.flatMap(Float.init), (0...1).contains(f) {
          windows.append(.tukey(fraction: f, subdivisions: 1))
        }
      case "subdivide_tukey":
        if let n = arguments.first.flatMap({ Int($0) }), n > 1 {
          let f = arguments.dropFirst().first.flatMap(Float.init) ?? 0.5
          if (0...1).contains(f) { windows.append(.tukey(fraction: f, subdivisions: min(32, n))) }
        }
      case "partial_tukey", "punchout_tukey":
        guard let n = arguments.first.flatMap({ Int($0) }), n >= 1, n < 32 - windows.count else {
          continue
        }
        let punch = name == "punchout_tukey"
        let overlap = min(
          0.99, arguments.dropFirst().first.flatMap(Float.init) ?? (punch ? 0.2 : 0.1))
        let f = arguments.dropFirst(2).first.flatMap(Float.init) ?? 0.2
        guard overlap.isFinite && f.isFinite else { continue }
        if n == 1 {
          windows.append(.tukey(fraction: f, subdivisions: 1))
          continue
        }
        let units = 1 / (1 - overlap) - 1
        let divisor = Float(n) + units
        for i in 0..<n {
          windows.append(
            .partial(
              fraction: f, start: Float(i) / divisor, end: (Float(i + 1) + units) / divisor,
              punch: punch))
        }
      default: continue
      }
      if windows.count >= 32 { break }
    }
    return windows.isEmpty ? [.tukey(fraction: 0.5, subdivisions: 1)] : windows
  }
  var subdivisions: Int {
    if case .tukey(_, let n) = self { return n }
    return 1
  }

  // FLAC forms cosine arguments in single precision. The two polynomials from
  // Arm optimized-routines reproduce the scalar Linux libm rounding on Apple
  // platforms too. Window arguments are bounded by the taper's Fourier order.
  // Copyright (c) 2018-2026, Arm Limited. See COPYING.Arm.
  private func windowCosine(_ angle: Float) -> Float {
    let quadrant = Int((Double(angle) * 0x1.45f306dc9c883p-1).rounded())
    let x = Double(angle) - Double(quadrant) * 0x1.921fb54442d18p0
    let square = x * x
    if quadrant.isMultiple(of: 2) {
      let fourth = square * square
      let base = 1 - square * 0x1.ffffffd0c621cp-2
      let tail = -0x1.6c087e89a359dp-10 + square * 0x1.99343027bf8c3p-16
      let cosine = (base + fourth * 0x1.55553e1068f19p-5) + (fourth * square) * tail
      return Float(quadrant & 2 == 0 ? cosine : -cosine)
    }
    let cube = x * square
    let base = x - cube * 0x1.555545995a603p-3
    let tail = 0x1.1107605230bc4p-7 - square * 0x1.994eb3774cf24p-13
    let sine = base + (cube * square) * tail
    return Float(quadrant & 2 == 0 ? -sine : sine)
  }

  func values(count: Int) -> [Float] {
    let end = count - 1
    let half = Double(end) * 0.5
    func cosine(_ i: Int, _ d: Int) -> Float {
      windowCosine(Float(Double.pi * Double(i) / Double(d)))
    }
    func ramp(_ i: Int, _ n: Int) -> Float { 0.5 - 0.5 * cosine(i, n) }
    switch self {
    case .rectangle: return Array(repeating: 1, count: count)
    case .tukey(let f, let n):
      let fraction = f / Float(n)
      if fraction >= 1 { return LPCWindow.cosine([0.5, -0.5]).values(count: count) }
      let taper = Int(max(0, fraction) * 0.5 * Float(count)) - 1
      var window = [Float](repeating: 1, count: count)
      if taper > 0 {
        for i in 0...taper {
          window[i] = ramp(i, taper)
          window[end - taper + i] = ramp(i + taper, taper)
        }
      }
      return window
    case .partial(let f, let start, let finish, let punch):
      let a = min(count, max(0, Int(start * Float(count))))
      let b = min(count, max(0, Int(finish * Float(count))))
      let fraction = f <= 0 ? 0.05 : f >= 1 ? 0.95 : f
      func section(_ i: Int, _ length: Int) -> Float {
        guard i >= 0 && i < length else { return 0 }
        let n = Int(fraction * 0.5 * Float(length))
        if i < n { return ramp(i + 1, n) }
        if i >= length - n { return ramp(length - i, n) }
        return 1
      }
      return (0..<count).map { i in
        if punch { return i < a ? section(i, a) : section(i - b, count - b) }
        return section(i - a, b - a)
      }
    case .bartlett:
      return (0..<count).map {
        $0 <= end / 2 ? 2 * Float($0) / Float(end) : 2 - 2 * Float($0) / Float(end)
      }
    case .bartlettHann:
      return (0..<count).map { i in
        let ratio = Float(i) / Float(end)
        return 0.62 - 0.48 * abs(ratio - 0.5) - 0.38
          * windowCosine(Float(2 * Double.pi * Double(ratio)))
      }
    case .triangle: return (0..<count).map { Float(2 * min($0 + 1, count - $0)) / Float(count + 1) }
    case .connes:
      return (0..<count).map {
        let k = (Double($0) - half) / half
        let v = 1 - k * k
        return Float(v * v)
      }
    case .welch:
      return (0..<count).map {
        let k = (Double($0) - half) / half
        return Float(1 - k * k)
      }
    case .gauss(let deviation):
      return (0..<count).map {
        let k = (Double($0) - half) / (Double(deviation) * half)
        return Float(exp(-0.5 * k * k))
      }
    case .cosine(let coefficients):
      return (0..<count).map { i in
        var sample = coefficients[0]
        for k in 1..<coefficients.count { sample += coefficients[k] * cosine(2 * k * i, end) }
        return sample
      }
    }
  }
}
