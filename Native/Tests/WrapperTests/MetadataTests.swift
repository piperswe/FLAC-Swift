import FLACXX
import WrapperInspection
// Swift clients of the original C++ public wrappers. See COPYING.Xiph.
import XCTest

final class WrapperMetadataTests: XCTestCase {
  func testStreamInfoAndPadding() {
    var stream = FLAC.Metadata.StreamInfo()
    stream.set_min_blocksize(576)
    stream.set_max_blocksize(4096)
    stream.set_sample_rate(44100)
    stream.set_channels(2)
    stream.set_bits_per_sample(24)
    stream.set_total_samples(123456)
    XCTAssertEqual(stream.get_min_blocksize(), 576)
    XCTAssertEqual(stream.get_max_blocksize(), 4096)
    XCTAssertEqual(stream.get_sample_rate(), 44100)
    XCTAssertEqual(stream.get_channels(), 2)
    XCTAssertEqual(stream.get_bits_per_sample(), 24)
    XCTAssertEqual(stream.get_total_samples(), 123456)
    var padding = FLAC.Metadata.Padding()
    padding.set_length(8172)
    XCTAssertEqual(paddingLength(padding), 8172)
  }

  func testApplicationCopy() {
    var app = FLAC.Metadata.Application()
    XCTAssertTrue(app.set_data([1, 2, 3], 3))
    XCTAssertEqual(applicationLength(app), 7)
    var copy = app
    XCTAssertTrue(copy.set_data([4, 5], 2))
    XCTAssertEqual(firstApplicationByte(copy), 4)
    XCTAssertEqual(firstApplicationByte(app), 1)
  }
}
