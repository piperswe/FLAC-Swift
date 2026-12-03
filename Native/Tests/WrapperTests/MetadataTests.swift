import CFLAC
import FLACXX
import WrapperInspection
// Swift clients of the original C++ public wrappers. See COPYING.Xiph.
import XCTest

final class WrapperMetadataTests: XCTestCase {
  func testStreamInfoAndPadding() {
    var stream = FLAC.Metadata.StreamInfo()
    stream.set_min_blocksize(576)
    stream.set_max_blocksize(4096)
    stream.set_min_framesize(0)
    stream.set_max_framesize(0)
    let md5 = [UInt8](repeating: 0, count: 16)
    stream.set_md5sum(md5)
    XCTAssertTrue(streamMD5Equals(stream, md5))
    XCTAssertEqual(stream.get_min_framesize(), 0)
    XCTAssertEqual(stream.get_max_framesize(), 0)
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
    let id: [UInt8] = [0xfe, 0xdc, 0xba, 0x98]
    var payload: [UInt8] = [0xf0, 0xe1, 0xd2, 0xc3]
    app.set_id(id)
    XCTAssertTrue(app.set_data(&payload, 4, true))
    XCTAssertTrue(applicationEquals(app, id, payload, 4))
    XCTAssertTrue(app.set_data([1, 2, 3], 3))
    XCTAssertEqual(applicationLength(app), 7)
    var copy = app
    XCTAssertTrue(copy.set_data([4, 5], 2))
    XCTAssertEqual(firstApplicationByte(copy), 4)
    XCTAssertEqual(firstApplicationByte(app), 1)
  }
}

extension WrapperMetadataTests {
  func testSeekTablePointOrderAndCopy() {
    var block = FLAC.Metadata.SeekTable()
    let first = FLAC__StreamMetadata_SeekPoint(
      sample_number: 0, stream_offset: 0, frame_samples: 576)
    let second = FLAC__StreamMetadata_SeekPoint(
      sample_number: 576, stream_offset: 89, frame_samples: 511)
    XCTAssertTrue(block.insert_point(0, second))
    XCTAssertTrue(block.insert_point(0, second))
    XCTAssertTrue(block.insert_point(1, first))
    XCTAssertFalse(block.is_legal())
    block.set_point(0, first)
    XCTAssertTrue(block.delete_point(0))
    XCTAssertTrue(block.is_legal())
    XCTAssertEqual(block.get_num_points(), 2)
    let point = block.get_point(1)
    XCTAssertEqual(point.sample_number, second.sample_number)
    XCTAssertEqual(point.stream_offset, second.stream_offset)
    XCTAssertEqual(point.frame_samples, second.frame_samples)
    var copy = block
    XCTAssertTrue(copy.resize_points(0))
    XCTAssertEqual(block.get_num_points(), 2)
  }

  func testVorbisCommentEntriesAndEditing() {
    typealias Entry = FLAC.Metadata.VorbisComment.Entry
    XCTAssertTrue(Entry().is_valid())
    let second = Entry("name2=value2", 12)
    let third = Entry("name3", "value3", 6)
    for entry in [second, Entry("name2=value2"), third, Entry("name3", "value3")] {
      XCTAssertTrue(entry.is_valid())
      XCTAssertEqual(entry.get_field_length(), 12)
      XCTAssertEqual(entry.get_field_name_length(), 5)
      XCTAssertEqual(entry.get_field_value_length(), 6)
    }
    var entry = second
    XCTAssertTrue(rawEntryEquals(entry, "name2=value2"))
    XCTAssertTrue(entryPartsEqual(entry, "name2", "value2"))
    XCTAssertTrue(entry.set_field_name("name1"))
    XCTAssertTrue(entryHasField(entry, "name1=value2"))
    XCTAssertTrue(entry.set_field_value("value1", 6))
    XCTAssertTrue(entryHasField(entry, "name1=value1"))
    XCTAssertTrue(entry.set_field_value("value1"))
    XCTAssertTrue(entryPartsEqual(entry, "name1", "value1"))
    XCTAssertTrue(entry.set_field("name0=value0", 12))
    XCTAssertTrue(entryHasField(entry, "name0=value0"))
    XCTAssertTrue(entry.set_field("name0=value0"))
    XCTAssertTrue(entryPartsEqual(entry, "name0", "value0"))
    var copy = second
    XCTAssertTrue(copy.set_field_name("newName"))
    XCTAssertTrue(copy.set_field_value("value", 5))
    XCTAssertTrue(entryHasField(copy, "newName=value"))
    XCTAssertTrue(entryHasField(second, "name2=value2"))
    XCTAssertTrue(copy.set_field("A=B", 3))
    XCTAssertTrue(entryHasField(copy, "A=B"))
    var block = FLAC.Metadata.VorbisComment()
    XCTAssertEqual(block.get_num_comments(), 0)
    XCTAssertTrue(block.set_vendor_string(Array("mame0".utf8) + [0]))
    XCTAssertTrue(vendorEquals(block, "mame0"))
    XCTAssertTrue(block.append_comment(third))
    XCTAssertTrue(block.append_comment(second))
    XCTAssertTrue(entryHasField(block.get_comment(0), "name3=value3"))
    XCTAssertTrue(entryHasField(block.get_comment(1), "name2=value2"))
    XCTAssertTrue(block.delete_comment(0))
    XCTAssertTrue(entryHasField(block.get_comment(0), "name2=value2"))
    XCTAssertTrue(block.delete_comment(0))
    XCTAssertEqual(block.get_num_comments(), 0)
    XCTAssertTrue(block.insert_comment(0, third))
    XCTAssertTrue(block.insert_comment(0, third))
    XCTAssertTrue(block.insert_comment(1, second))
    XCTAssertTrue(block.set_comment(0, second))
    XCTAssertTrue(block.delete_comment(0))
    XCTAssertTrue(entryHasField(block.get_comment(0), "name2=value2"))
    XCTAssertTrue(entryHasField(block.get_comment(1), "name3=value3"))
  }

  func testCueSheetTrackConstructorsAndFields() {
    let blank = FLAC.Metadata.CueSheet.Track()
    let copy = copyRawTrack(blank)
    var track = copy
    for value in [blank, copy, track] {
      XCTAssertTrue(value.is_valid())
      XCTAssertEqual(value.get_offset(), 0)
      XCTAssertEqual(value.get_number(), 0)
      XCTAssertTrue(trackISRCEquals(value, ""))
      XCTAssertEqual(value.get_type(), 0)
      XCTAssertFalse(value.get_pre_emphasis())
      XCTAssertEqual(value.get_num_indices(), 0)
    }
    track.set_offset(588)
    track.set_number(1)
    track.set_isrc("ABCDE1234567")
    track.set_type(1)
    track.set_pre_emphasis(true)
    XCTAssertEqual(track.get_offset(), 588)
    XCTAssertEqual(track.get_number(), 1)
    XCTAssertTrue(trackISRCEquals(track, "ABCDE1234567"))
    XCTAssertEqual(track.get_type(), 1)
    XCTAssertTrue(track.get_pre_emphasis())
    XCTAssertTrue(trackISRCEquals(copy, ""))
  }

  func testCueSheetTrackAndIndexEditing() {
    var cue = FLAC.Metadata.CueSheet()
    XCTAssertTrue(catalogEquals(cue, ""))
    XCTAssertEqual(cue.get_lead_in(), 0)
    XCTAssertFalse(cue.get_is_cd())
    XCTAssertEqual(cue.get_num_tracks(), 0)
    cue.set_media_catalog_number(
      Array("1234567890123".utf8CString) + Array(repeating: 0, count: 115))
    XCTAssertTrue(catalogEquals(cue, "1234567890123"))
    cue.set_lead_in(588)
    cue.set_is_cd(true)
    XCTAssertEqual(cue.get_lead_in(), 588)
    XCTAssertTrue(cue.get_is_cd())
    var first = FLAC.Metadata.CueSheet.Track()
    XCTAssertTrue(first.is_valid())
    first.set_offset(588)
    first.set_number(1)
    first.set_pre_emphasis(true)
    first.set_type(1)
    var second = first
    second.set_offset(1176)
    second.set_number(2)
    XCTAssertTrue(cue.insert_track(0, first))
    XCTAssertTrue(cue.insert_track(1, second))
    XCTAssertEqual(cue.get_track(0).get_number(), 1)
    XCTAssertTrue(cue.get_track(0).get_pre_emphasis())
    XCTAssertEqual(cue.get_track(0).get_type(), 1)
    XCTAssertEqual(cue.get_track(1).get_offset(), 1176)
    var index = FLAC__StreamMetadata_CueSheet_Index(offset: 588 * 4, number: 1)
    XCTAssertTrue(cue.insert_index(0, 0, index))
    XCTAssertEqual(cue.get_track(0).get_index(0).offset, index.offset)
    var track = cue.get_track(0)
    index.offset = 588 * 5
    track.set_index(0, index)
    XCTAssertEqual(track.get_index(0).offset, index.offset)
    XCTAssertEqual(cue.get_track(0).get_index(0).offset, 588 * 4)
    index.offset = 588 * 6
    cue.set_index(0, 0, index)
    XCTAssertEqual(cue.get_track(0).get_index(0).offset, index.offset)
    XCTAssertTrue(cue.delete_index(0, 0))
    XCTAssertEqual(cue.get_track(0).get_num_indices(), 0)
    XCTAssertTrue(cue.set_track(0, second))
    XCTAssertTrue(cue.delete_track(0))
    XCTAssertEqual(cue.get_num_tracks(), 1)
    XCTAssertEqual(cue.get_track(0).get_number(), 2)
  }

  func testPictureFieldsAndData() {
    var picture = FLAC.Metadata.Picture()
    XCTAssertEqual(picture.get_type(), FLAC__STREAM_METADATA_PICTURE_TYPE_OTHER)
    picture.set_type(FLAC__STREAM_METADATA_PICTURE_TYPE_MEDIA)
    XCTAssertEqual(picture.get_type(), FLAC__STREAM_METADATA_PICTURE_TYPE_MEDIA)
    XCTAssertTrue(picture.set_mime_type("qmage/jpeg"))
    XCTAssertTrue(pictureMimeEquals(picture, "qmage/jpeg"))
    XCTAssertTrue(picture.set_description(Array("qesc".utf8) + [0]))
    XCTAssertTrue(pictureDescriptionEquals(picture, "qesc"))
    XCTAssertEqual(
      [picture.get_width(), picture.get_height(), picture.get_depth(), picture.get_colors()],
      [0, 0, 0, 0])
    picture.set_width(400)
    picture.set_height(200)
    picture.set_depth(16)
    picture.set_colors(65536)
    XCTAssertEqual(
      [picture.get_width(), picture.get_height(), picture.get_depth(), picture.get_colors()],
      [400, 200, 16, 65536])
    XCTAssertEqual(picture.get_data_length(), 0)
    let bytes = Array("qOMEJPEGDATA".utf8)
    XCTAssertTrue(picture.set_data(bytes, UInt32(bytes.count)))
    var copy = picture
    XCTAssertTrue(copy.set_data([42], 1))
    XCTAssertTrue(pictureDataEquals(picture, bytes, UInt32(bytes.count)))
    XCTAssertTrue(pictureDataEquals(copy, [42], 1))
  }
}
