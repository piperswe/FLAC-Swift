import CFLAC
// Vectors from FLAC 1.5.0 src/test_libFLAC/format.c. See COPYING.Xiph.
import XCTest

final class FormatTests: XCTestCase {
  func testSampleRateValidityAndSubset() {
    let cases: [(UInt32, Bool, Bool)] = [
      (0, true, true),
      (1, true, true),
      (9, true, true),
      (10, true, true),
      (4000, true, true),
      (8000, true, true),
      (11025, true, true),
      (12000, true, true),
      (16000, true, true),
      (22050, true, true),
      (24000, true, true),
      (32000, true, true),
      (32768, true, true),
      (44100, true, true),
      (48000, true, true),
      (65000, true, true),
      (65535, true, true),
      (65536, true, false),
      (65540, true, true),
      (65550, true, true),
      (65555, true, false),
      (66000, true, true),
      (66001, true, false),
      (96000, true, true),
      (100000, true, true),
      (100001, true, false),
      (192000, true, true),
      (500000, true, true),
      (500001, true, false),
      (500010, true, true),
      (655349, true, false),
      (655350, true, true),
      (655351, true, false),
      (655360, true, false),
      (700000, true, false),
      (700010, true, false),
      (705600, true, false),
      (768000, true, false),
      (1_000_000, true, false),
      (1_048_575, true, false),
      (1_100_000, false, false),
    ]
    for (rate, valid, subset) in cases {
      XCTAssertEqual(FLAC__format_sample_rate_is_valid(rate) != 0, valid, "rate \(rate)")
      XCTAssertEqual(FLAC__format_sample_rate_is_subset(rate) != 0, subset, "subset \(rate)")
    }
  }

  func testCommentNames() {
    let cases: [([UInt8], Bool)] = [
      ([0], true),
      ([97, 0], true),
      ([61, 0], false),
      ([97, 61, 0], false),
      ([1, 0], false),
      ([31, 0], false),
      ([125, 0], true),
      ([126, 0], false),
      ([255, 0], false),
    ]
    for (bytes, valid) in cases {
      bytes.withUnsafeBytes { buffer in
        XCTAssertEqual(
          FLAC__format_vorbiscomment_entry_name_is_legal(
            buffer.bindMemory(to: CChar.self).baseAddress) != 0, valid)
      }
    }
  }
  func testCommentValues() {
    let cases: [([UInt8], UInt32, Bool)] = [
      ([0], 0, true),
      ([0], 1, true),
      ([1, 0], 1, true),
      ([127, 0], 1, true),
      ([128, 0], 1, false),
      ([129, 0], 1, false),
      ([192, 0], 1, false),
      ([224, 0], 1, false),
      ([240, 0], 1, false),
      ([192, 65, 0], 2, false),
      ([193, 65, 0], 2, false),
      ([192, 133, 0], 2, false),
      ([193, 133, 0], 2, false),
      ([194, 133, 0], 2, true),
      ([224, 65, 0], 2, false),
      ([225, 65, 0], 2, false),
      ([224, 133, 0], 2, false),
      ([225, 133, 0], 2, false),
      ([224, 133, 65, 0], 3, false),
      ([225, 133, 65, 0], 3, false),
      ([224, 133, 128, 0], 3, false),
      ([224, 149, 128, 0], 3, false),
      ([224, 165, 128, 0], 3, true),
      ([225, 133, 128, 0], 3, true),
      ([225, 149, 128, 0], 3, true),
      ([225, 165, 128, 0], 3, true),
    ]
    for (bytes, count, valid) in cases {
      XCTAssertEqual(
        FLAC__format_vorbiscomment_entry_value_is_legal(bytes, count) != 0, valid, "bytes \(bytes)")
    }
  }
  func testCommentTerminatedValues() {
    let cases: [([UInt8], UInt32, Bool)] = [
      ([0], .max, true),
      ([1, 0], .max, true),
      ([127, 0], .max, true),
      ([128, 0], .max, false),
      ([129, 0], .max, false),
      ([192, 0], .max, false),
      ([224, 0], .max, false),
      ([240, 0], .max, false),
      ([192, 65, 0], .max, false),
      ([193, 65, 0], .max, false),
      ([192, 133, 0], .max, false),
      ([193, 133, 0], .max, false),
      ([194, 133, 0], .max, true),
      ([224, 65, 0], .max, false),
      ([225, 65, 0], .max, false),
      ([224, 133, 0], .max, false),
      ([225, 133, 0], .max, false),
      ([224, 133, 65, 0], .max, false),
      ([225, 133, 65, 0], .max, false),
      ([224, 133, 128, 0], .max, false),
      ([224, 149, 128, 0], .max, false),
      ([224, 165, 128, 0], .max, true),
      ([225, 133, 128, 0], .max, true),
      ([225, 149, 128, 0], .max, true),
      ([225, 165, 128, 0], .max, true),
    ]
    for (bytes, count, valid) in cases {
      XCTAssertEqual(
        FLAC__format_vorbiscomment_entry_value_is_legal(bytes, count) != 0, valid, "bytes \(bytes)")
    }
  }
  func testCommentEntries() {
    let cases: [([UInt8], UInt32, Bool)] = [
      ([0], 0, false),
      ([97, 0], 1, false),
      ([61, 0], 1, true),
      ([97, 61, 0], 2, true),
      ([1, 61, 0], 2, false),
      ([31, 61, 0], 2, false),
      ([125, 61, 0], 2, true),
      ([126, 61, 0], 2, false),
      ([255, 61, 0], 2, false),
      ([97, 61, 1, 0], 3, true),
      ([97, 61, 127, 0], 3, true),
      ([97, 61, 128, 0], 3, false),
      ([97, 61, 129, 0], 3, false),
      ([97, 61, 192, 0], 3, false),
      ([97, 61, 224, 0], 3, false),
      ([97, 61, 240, 0], 3, false),
      ([97, 61, 192, 65, 0], 4, false),
      ([97, 61, 193, 65, 0], 4, false),
      ([97, 61, 192, 133, 0], 4, false),
      ([97, 61, 193, 133, 0], 4, false),
      ([97, 61, 194, 133, 0], 4, true),
      ([97, 61, 224, 65, 0], 4, false),
      ([97, 61, 225, 65, 0], 4, false),
      ([97, 61, 224, 133, 0], 4, false),
      ([97, 61, 225, 133, 0], 4, false),
      ([97, 61, 224, 133, 65, 0], 5, false),
      ([97, 61, 225, 133, 65, 0], 5, false),
      ([97, 61, 224, 133, 128, 0], 5, false),
      ([97, 61, 224, 149, 128, 0], 5, false),
      ([97, 61, 224, 165, 128, 0], 5, true),
      ([97, 61, 225, 133, 128, 0], 5, true),
      ([97, 61, 225, 149, 128, 0], 5, true),
      ([97, 61, 225, 165, 128, 0], 5, true),
    ]
    for (bytes, count, valid) in cases {
      XCTAssertEqual(
        FLAC__format_vorbiscomment_entry_is_legal(bytes, count) != 0, valid, "bytes \(bytes)")
    }
  }
}
