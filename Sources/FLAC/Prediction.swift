// Prediction and partition-cost algorithms derived from libFLAC 1.5.0.
// Copyright (C) Josh Coalson and Xiph.Org Foundation. See COPYING.Xiph.
import Foundation

public struct EncoderOptions: Sendable {
  public var computeMD5 = true
  public var blockSize, maximumLPCOrder, maximumPartitionOrder: Int
  public var midSide, looseMidSide, exhaustiveModelSearch: Bool
  var customWindows: [LPCWindow]?
  /// Use the window specification accepted by FLAC 1.5.0, including semicolon-separated lists.
  public mutating func setApodization(_ specification: String) {
    customWindows = LPCWindow.parse(specification)
  }
  public var tukeyParts: Int
  public var tukeyFraction: Float = 0.5
  public var coefficientPrecision: Int = 0
  public var minimumPartitionOrder = 0
  public var searchCoefficientPrecision = false
  public var limitMinimumBitrate = false
  public var allowConstant = true, allowVerbatim = true, allowFixed = true
  public var verify = false
  public var threads = 1
  public init(level: Int = 5) throws {
    guard (0...8).contains(level) else { throw FLACError.invalid("compression level") }
    blockSize = level < 3 ? 1152 : 4096
    maximumLPCOrder = [0, 0, 0, 6, 8, 8, 8, 12, 12][level]
    maximumPartitionOrder = [3, 3, 3, 4, 4, 5, 6, 6, 6][level]
    tukeyParts = [1, 1, 1, 1, 1, 1, 2, 2, 3][level]
    midSide = level != 0 && level != 3
    looseMidSide = level == 1 || level == 4
    exhaustiveModelSearch = false
  }
  /// Whether the format and predictor limits fit the FLAC Streamable Subset.
  public func isStreamableSubset(format: PCMFormat) -> Bool {
    let rate = format.sampleRate
    return [8, 12, 16, 20, 24, 32].contains(format.bitsPerSample)
      && rate < 655360 && (rate < 65536 || rate.isMultiple(of: 10))
      && (16...16384).contains(blockSize) && (0...8).contains(maximumPartitionOrder)
      && (0...32).contains(maximumLPCOrder) && maximumLPCOrder <= blockSize
      && (rate > 48000 || (blockSize <= 4608 && maximumLPCOrder <= 12))
  }

  func validate() throws {
    guard (16...65535).contains(blockSize), (0...min(blockSize, 32)).contains(maximumLPCOrder),
      (0...15).contains(maximumPartitionOrder), (0...15).contains(minimumPartitionOrder),
      (1...32).contains(tukeyParts),
      (0...1).contains(tukeyFraction),
      coefficientPrecision == 0 || (5...15).contains(coefficientPrecision),
      (1...128).contains(threads)
    else { throw FLACError.invalid("encoder options") }
  }
  func precision(depth: Int) -> Int {
    if coefficientPrecision != 0 { return coefficientPrecision }
    if depth < 16 { return max(5, 2 + depth / 2) }
    if depth > 16 { return blockSize <= 384 ? 13 : blockSize <= 1152 ? 14 : 15 }
    return 7 + [192, 384, 576, 1152, 2304, 4608].filter { $0 < blockSize }.count
  }
}

struct RiceCoding {
  let residual: [Int64]
  let partitionOrder: Int
  let parameters: [Int]
  let cost: Int
  func write(_ w: inout BitWriter, order: Int) {
    let wide = parameters.contains { $0 >= 15 }
    w.put(wide ? 1 : 0, 2)
    w.put(partitionOrder, 4)
    let size = (residual.count + order) >> partitionOrder
    var i = 0
    for (p, k) in parameters.enumerated() {
      w.put(k, wide ? 5 : 4)
      let end = i + size - (p == 0 ? order : 0)
      while i < end {
        let v = residual[i]
        let folded = UInt64(bitPattern: (v << 1) ^ (v >> 63))
        var zeros = Int(folded >> k)
        while zeros >= 64 {
          w.put(0, 64)
          zeros -= 64
        }
        w.put(0, zeros)
        w.put(1, 1)
        w.put(folded, k)
        i += 1
      }
    }
  }

  init?(_ residual: [Int64], order: Int, minPartition: Int, maxPartition: Int, depth: Int) {
    guard residual.allSatisfy({ $0 > Int64(Int32.min) && $0 <= Int64(Int32.max) }) else {
      return nil
    }
    let n = residual.count + order
    var prefix: [Int64] = [0]
    prefix.reserveCapacity(residual.count + 1)
    var total: Int64 = 0
    for v in residual {
      total += abs(v)
      prefix.append(total)
    }
    var best = Int.max
    var bestOrder = 0
    var bestParameters: [Int] = []
    var maximum = min(maxPartition, n.trailingZeroBitCount)
    while maximum > 0 && (n >> maximum) <= order { maximum -= 1 }
    for p in (min(minPartition, maximum)...maximum).reversed() {
      let size = n >> p
      guard size > order else { continue }
      var cost: Int64 = 6
      var params: [Int] = []
      var start = 0
      for group in 0..<(1 << p) {
        let length = size - (group == 0 ? order : 0)
        let sum = prefix[start + length] - prefix[start]
        let mean = (max(0, sum - 1) * Int64(0x40000 / length)) >> 18
        let k = min(Int64.bitWidth - mean.leadingZeroBitCount, depth > 16 ? 30 : 14)
        cost += Int64(4 + (1 + k) * length - length / 2) + (k == 0 ? sum * 2 : sum >> (k - 1))
        params.append(k)
        start += length
      }
      if cost < best {
        best = Int(cost)
        bestOrder = p
        bestParameters = params
      }
    }
    guard best < Int.max else { return nil }
    self.residual = residual
    self.partitionOrder = bestOrder
    self.parameters = bestParameters
    self.cost = best
  }
}

struct Predictor {
  let coefficients: [Int64]
  let shift, precision: Int
}

private func lpcModels(_ samples: [Int64], options: EncoderOptions, depth: Int, streamDepth: Int)
  -> [Predictor]
{
  let count = samples.count
  let order = min(options.maximumLPCOrder, count - 1)
  guard order > 0 else { return [] }
  let precision = options.precision(depth: streamDepth)
  func correlation(_ start: Int, _ size: Int, window: [Float], partial: Bool) -> [Double] {
    var data = [Double](repeating: 0, count: size)
    for i in 0..<size {
      if partial && size % 2 == 1 && i == size - 1 { continue }
      let j = partial && i >= size / 2 ? count - 2 * (size / 2) + i : i
      data[i] = Double(Float(samples[start + i]) * window[j])
    }
    return (0...order).map { lag in
      var sum = 0.0
      for i in lag..<size { sum += data[i] * data[i - lag] }
      return sum
    }
  }
  var windows: [[Double]] = []
  for shape in options.customWindows ?? [
    .tukey(fraction: options.tukeyFraction, subdivisions: options.tukeyParts)
  ] {
    let window = shape.values(count: count)
    let parts = shape.subdivisions
    let root = correlation(0, count, window: window, partial: false)
    windows.append(root)
    if parts > 1 {
      for divisions in 2...parts where count / divisions > 32 {
        for segment in 0..<divisions {
          let partial = correlation(
            segment * count / divisions, count / divisions, window: window, partial: true)
          windows.append(partial)
          if divisions > 2 {
            var punch = partial
            for i in 0..<order { punch[i] = root[i] - partial[i] }
            windows.append(punch)
          }
        }
      }
    }
  }
  var models: [Predictor] = []
  for ac in windows where ac[0] > 0 {
    var coeff: [Double] = []
    var candidates: [(Double, [Double])] = []
    var error = ac[0]
    for i in 0..<order {
      var reflection = -ac[i + 1]
      // The pinned scalar encoder sums adjacent products before subtraction.
      // With a nearly singular autocorrelation matrix this affects quantized LPC.
      var j = 0
      while j + 1 < i {
        reflection -= coeff[j] * ac[i - j] + coeff[j + 1] * ac[i - j - 1]
        j += 2
      }
      if j < i { reflection -= coeff[j] * ac[i - j] }
      reflection /= error
      let previous = coeff
      for j in 0..<i { coeff[j] += reflection * previous[i - 1 - j] }
      coeff.append(reflection)
      error *= 1 - reflection * reflection
      guard error.isFinite else { break }
      // Rounding can produce a negative error for one order and a positive one at the next.
      if error < 0 { continue }
      let estimate = error == 0 ? 0 : max(0, 0.5 * log2(error * 0.5 / Double(count)))
      let k = i + 1
      candidates.append(
        (
          estimate * Double(count - k)
            + Double(k * (depth + (options.searchCoefficientPrecision ? 5 : precision))),
          coeff.map { Double(Float(-$0)) }
        ))
      if error == 0 { break }
    }
    if !options.exhaustiveModelSearch, let best = candidates.min(by: { $0.0 < $1.0 }) {
      candidates = [best]
    }
    for (_, c) in candidates {
      guard let largest = c.map(abs).max(), largest.isFinite, largest > 0 else { continue }
      let upper =
        depth <= 17 ? min(15, 32 - depth - (Int.bitWidth - 1 - c.count.leadingZeroBitCount)) : 15
      let standardBits = min(precision, upper)
      let range =
        options.searchCoefficientPrecision ? 5...max(5, upper) : standardBits...standardBits
      for bits in range {
        let shift = min(15, bits - 2 - largest.exponent)
        guard shift >= -16 else { continue }
        let limit = Double(1 << (bits - 1))
        let scale = pow(2.0, Double(shift))
        var roundingError = 0.0
        let q = c.map { value -> Int64 in
          roundingError += value * scale
          let result = min(limit - 1, max(-limit, roundingError.rounded()))
          roundingError -= result
          return Int64(result)
        }
        models.append(Predictor(coefficients: q, shift: max(0, shift), precision: bits))
      }
    }
  }
  return models
}

struct EncodedSubframe {
  let samples: [Int64]
  let depth, wasted: Int
  var type: Int
  var cost: Int
  var model: Predictor?
  var rice: RiceCoding?

  init(_ signal: [Int64], width: Int, streamDepth: Int, options: EncoderOptions) {
    let mask = signal.reduce(Int64(0), |)
    wasted = mask == 0 ? (width == 33 ? 1 : 0) : min(mask.trailingZeroBitCount, width - 1)
    let shift = wasted
    samples = wasted == 0 ? signal : signal.map { $0 >> shift }
    depth = width - wasted
    type = 1
    cost = 8 + wasted + samples.count * depth
    guard samples.count > 4 else { return }
    if !options.allowVerbatim { cost = Int.max }
    if options.allowConstant && (depth < 28 || mask != 0)
      && samples.allSatisfy({ $0 == samples[0] })
    {
      type = 0
      cost = 8 + wasted + depth
      return
    }
    var differences = [samples]
    for _ in 1...4 {
      let last = differences.last!
      differences.append(zip(last.dropFirst(), last).map(-))
    }
    // The wide-sample path includes every residual and discards orders whose
    // residuals cannot be represented or whose error did not improve.
    let sampleDepth = depth
    let wide = sampleDepth >= 28
    var bestError = Int64.max
    var bestOrder = 0
    var candidateOrders: [Int] = []
    for (order, values) in differences.enumerated() {
      let residuals = values.dropFirst(wide ? 0 : 4 - order)
      var sum: Int64 = 0
      var maximum: Int64 = 0
      for residual in residuals {
        let magnitude = abs(residual)
        sum += magnitude
        if wide { maximum = max(maximum, magnitude) }
      }
      if wide && (maximum > Int32.max || sum >= bestError) { continue }
      if sum < bestError {
        bestError = sum
        bestOrder = order
      }
      let expectedBits =
        sum == 0 ? 0 : Float(log(log(2.0) * Double(sum) / Double(signal.count - 4)) / log(2.0))
      if expectedBits < Float(sampleDepth) { candidateOrders.append(order) }
    }
    for order in candidateOrders
    where (options.exhaustiveModelSearch || order == bestOrder)
      && (options.allowFixed || (!options.allowVerbatim && options.maximumLPCOrder == 0))
    {
      if let choice = RiceCoding(
        differences[order], order: order, minPartition: options.minimumPartitionOrder,
        maxPartition: options.maximumPartitionOrder, depth: streamDepth)
      {
        let size = 8 + wasted + depth * order + choice.cost
        if size < cost {
          cost = size
          type = 8 + order
          rice = choice
        }
      }
    }
    for candidate in lpcModels(samples, options: options, depth: depth, streamDepth: streamDepth) {
      let order = candidate.coefficients.count
      var residual: [Int64] = []
      for i in order..<samples.count {
        var prediction: Int64 = 0
        for j in 0..<order { prediction += samples[i - j - 1] * candidate.coefficients[j] }
        residual.append(samples[i] - (prediction >> candidate.shift))
      }
      if let choice = RiceCoding(
        residual, order: order, minPartition: options.minimumPartitionOrder,
        maxPartition: options.maximumPartitionOrder, depth: streamDepth)
      {
        let size = 8 + wasted + 9 + order * (depth + candidate.precision) + choice.cost
        if size < cost {
          cost = size
          type = 31 + order
          model = candidate
          rice = choice
        }
      }
    }
    if cost == Int.max { cost = 8 + wasted + samples.count * depth }
  }
  func write(_ w: inout BitWriter) {
    w.put(type, 7)
    w.put(wasted > 0 ? 1 : 0, 1)
    if wasted > 0 { w.put(1, wasted) }
    if type == 0 {
      w.put(samples[0], depth)
      return
    }
    if type == 1 {
      for s in samples { w.put(s, depth) }
      return
    }
    let order = model?.coefficients.count ?? (type - 8)
    for v in samples.prefix(order) { w.put(v, depth) }
    if let model {
      w.put(model.precision - 1, 4)
      w.put(model.shift, 5)
      for c in model.coefficients { w.put(c, model.precision) }
    }
    rice!.write(&w, order: order)
  }
}
