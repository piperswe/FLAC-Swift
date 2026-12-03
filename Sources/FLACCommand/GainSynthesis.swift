/* replaygain_synthesis - Routines for applying ReplayGain to a signal
 * Copyright (C) 2002-2009  Josh Coalson
 * Copyright (C) 2011-2025  Xiph.Org Foundation
 *
 * This library is free software; you can redistribute it and/or
 * modify it under the terms of the GNU Lesser General Public
 * License as published by the Free Software Foundation; either
 * version 2.1 of the License, or (at your option) any later version.
 *
 * This library is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
 * Lesser General Public License for more details.
 *
 * You should have received a copy of the GNU Lesser General Public
 * License along with this library; if not, write to the Free Software
 * Foundation, Inc., 51 Franklin Street, Fifth Floor, Boston, MA  02110-1301  USA
 */
/*
 * This is an aggregation of pieces of code from John Edwards' WaveGain
 * program.  Mostly cosmetic changes were made; otherwise, the dithering
 * code is almost untouched and the gain processing was converted from
 * processing a whole file to processing chunks of samples.
 *
 * The original copyright notices for WaveGain's dither.c and wavegain.c
 * appear below:
 */
/*
 * (c) 2002 John Edwards
 * mostly lifted from work by Frank Klemm
 * random functions for dithering.
 */
/*
 * Copyright (C) 2002 John Edwards
 * Additional code by Magnus Holmgren and Gian-Carlo Pascutto
 */

import FLAC
import Foundation

private let shapingFilters: [[Float]] = [
  [Float](repeating: 0, count: 16),
  [
    0.85018292704024355931, 0.29089597350995344721, -0.05021866022121039450,
    -0.23545456294599161833,
    -0.58362726442227032096, -0.67038978965193036429, -0.38566861572833459221,
    -0.15218663390367969967,
    -0.02577543084864530676, 0.14119295297688728127, 0.22398848581628781612, 0.15401727203382084116,
    0.05216161232906000929, -0.00282237820999675451, -0.03042794608323867363,
    -0.03109780942998826024,
  ],
  [
    1.78827593892108555290, 0.95508210637394326553, -0.18447626783899924429,
    -0.44198126506275016437,
    -0.88404052492547413497, -1.42218907262407452967, -1.02037566838362314995,
    -0.34861755756425577264,
    -0.11490230170431934434, 0.12498899339968611803, 0.38065885268563131927, 0.31883491321310506562,
    0.10486838686563442765, -0.03105361685110374845, -0.06450524884075370758,
    -0.02939198261121969816,
  ],
  [
    2.89072132015058161445, 2.68932810943698754106, 0.21083359339410251227, -0.98385073324997617515,
    -1.11047823227097316719, -2.18954076314139673147, -2.36498032881953056225,
    -0.95484132880101140785,
    -0.23924057925542965158, -0.13865235703915925642, 0.43587843191057992846,
    0.65903257226026665927,
    0.24361815372443152787, -0.00235974960154720097, 0.01844166574603346289, 0.01722945988740875099,
  ],
]

struct GainSpecification {
  enum Limiter { case none, peak, hard }
  var album = true, shaping = 1, preamp = 0.0
  var limiter = Limiter.hard

  init(_ text: String?) throws {
    guard let text else { return }
    limiter = .none
    shaping = 0
    let scanner = Scanner(string: text)
    scanner.charactersToBeSkipped = nil
    preamp = scanner.scanDouble() ?? 0
    guard preamp.isFinite else { throw FLACError.invalid("ReplayGain preamp") }
    while !scanner.isAtEnd {
      switch scanner.scanCharacter() {
      case "a": album = true
      case "t": album = false
      case "l": limiter = .peak
      case "L": limiter = .hard
      case "n":
        guard let digit = scanner.scanCharacter(), let n = digit.wholeNumberValue, n < 4 else {
          throw FLACError.invalid("ReplayGain noise shaping")
        }
        shaping = n
      default: throw FLACError.invalid("ReplayGain synthesis option")
      }
    }
  }
}

// The release CLI shares the random sequence across files and resets filter history per stream.
final class DitherRandom {
  private var random1: UInt32 = 1, random2: UInt32 = 1
  func next() -> Double {
    let a = UInt32((random1 & 0xf5).nonzeroBitCount & 1)
    let b = UInt32(((random2 >> 25) & 0x63).nonzeroBitCount & 1)
    random1 = random1 >> 1 | a << 31
    random2 = random2 << 1 | b
    return Double(Int32(bitPattern: random1 ^ random2))
  }
}

final class GainSynthesis {
  private let format: PCMFormat
  private let hardLimit: Bool, shaping: Int
  private let scale, add, dither: Double
  private let mask: Int64
  private var noise: [[Float]], errors: [[Float]]
  private let random: DitherRandom
  private var index = 0

  init?(spec: GainSpecification, metadata: FLACMetadata, random: DitherRandom) {
    self.random = random
    format = metadata.streamInfo.format
    let bits = format.bitsPerSample
    guard bits <= 24, case .comments(_, let fields) = metadata.blocks.first(where: { $0.type == 4 })
    else { return nil }
    func number(_ key: String) -> Double? {
      guard let field = fields.first(where: { $0.uppercased().hasPrefix(key + "=") }),
        let number = Scanner(string: String(field.dropFirst(key.count + 1))).scanDouble(),
        number.isFinite
      else { return nil }
      return number
    }
    func factors(album: Bool) -> (Double, Double)? {
      let prefix = album ? "REPLAYGAIN_ALBUM_" : "REPLAYGAIN_TRACK_"
      guard let gain = number(prefix + "GAIN"), let peak = number(prefix + "PEAK"), peak >= 0 else {
        return nil
      }
      return (gain, peak)
    }
    guard let (gain, peak) = factors(album: spec.album) ?? factors(album: !spec.album) else {
      return nil
    }
    var factor = Float(pow(10, (gain + spec.preamp) * 0.05))
    if spec.limiter == .peak && peak > 0 { factor = min(factor, Float(1 / peak)) }
    guard factor.isFinite else { return nil }
    scale = Double(factor) / Double(1 << (bits - 1))
    hardLimit = spec.limiter == .hard
    shaping = spec.shaping
    let levels: [Float] = [92, 92, 88, 84, 81, 78, 74, 67, 0, 0]
    dither = Double(0.01 * levels[max(0, min(9, bits - 11 - spec.shaping))] / Float(1 << bits))
    mask = Int64(-1) << (32 - bits)
    add = 0.5 * Double((Int64(1) << (32 - bits)) - 1)
    noise = Array(repeating: Array(repeating: 0, count: 16), count: format.channels)
    errors = noise
  }

  private func filtered(_ history: [Float], _ offset: Int) -> Double {
    let coefficients = shapingFilters[shaping]
    var sum: Float = 0
    for i in 0..<16 { sum += history[i] * coefficients[(i + offset) & 15] }
    return Double(sum)
  }

  private func rounded(_ sample: Double) -> Int64 {
    let word = (sample + add + Double(0x001F_FFFD_8000_0000 as Int64)).bitPattern
    return Int64(bitPattern: word) &- 0x433F_FFFD_8000_0000
  }

  func apply(_ samples: [Int32]) -> [Int32] {
    let bits = format.bitsPerSample
    let storageBits = (bits + 7) / 8 * 8
    let limit = Int64(1) << (storageBits - 1)
    var output = samples
    let count = samples.count / format.channels
    for channel in 0..<format.channels {
      for i in 0..<count {
        let at = i * format.channels + channel
        var sample = Double(samples[at]) * scale
        if hardLimit && abs(sample) > 0.5 {
          sample =
            sample < 0 ? tanh((sample + 0.5) * 2) * 0.5 - 0.5 : tanh((sample - 0.5) * 2) * 0.5 + 0.5
        }
        sample *= 2_147_483_647
        var quantized: Int64
        if shaping == 0 {
          quantized = rounded(sample)
        } else {
          let phase = (i + index) & 15
          let slot = 15 - phase
          let feedback = dither * (random.next() + random.next()) - filtered(noise[channel], phase)
          noise[channel][slot] = Float(feedback)
          sample += Double(noise[channel][slot])
          quantized = rounded(sample + filtered(errors[channel], phase)) & mask
          errors[channel][slot] = Float(sample - Double(quantized))
        }
        output[at] = Int32(clamping: min(limit - 1, max(-limit, quantized >> (32 - storageBits))))
      }
    }
    index = (index + count) & 15
    return output
  }
}
