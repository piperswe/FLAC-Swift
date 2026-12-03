// Swift's C++ importer does not expose inherited or lifetime-bound pointer getters.
#pragma once
#include <FLAC++/metadata.h>

inline uint32_t paddingLength(const FLAC::Metadata::Padding &p) { return p.get_length(); }
inline uint32_t applicationLength(const FLAC::Metadata::Application &a) { return a.get_length(); }
inline unsigned firstApplicationByte(const FLAC::Metadata::Application &a) { return a.get_data()[0]; }

#include <cstring>

inline bool entryHasField(const FLAC::Metadata::VorbisComment::Entry &entry, const char *expected) {
    return entry.get_field_length() == std::strlen(expected) &&
           std::memcmp(entry.get_field(), expected, entry.get_field_length()) == 0;
}
inline bool vendorEquals(const FLAC::Metadata::VorbisComment &block, const char *expected) {
    return std::strcmp(reinterpret_cast<const char *>(block.get_vendor_string()), expected) == 0;
}
inline bool catalogEquals(const FLAC::Metadata::CueSheet &cue, const char *expected) {
    return std::strcmp(cue.get_media_catalog_number(), expected) == 0;
}
inline bool pictureMimeEquals(const FLAC::Metadata::Picture &picture, const char *expected) {
    return std::strcmp(picture.get_mime_type(), expected) == 0;
}
inline bool pictureDescriptionEquals(const FLAC::Metadata::Picture &picture, const char *expected) {
    return std::strcmp(reinterpret_cast<const char *>(picture.get_description()), expected) == 0;
}
inline bool pictureDataEquals(const FLAC::Metadata::Picture &picture, const unsigned char *expected, unsigned size) {
    return picture.get_data_length() == size && std::memcmp(picture.get_data(), expected, size) == 0;
}

// Swift does not import C++ assignment operators or derived-to-base conversions.
namespace inspection {
template<class T> struct Metadata {
    static unsigned length(const T &block) { return block.get_length(); }
    static bool valid(const T &block) { return block.is_valid(); }
    static bool equals(const T &block, const FLAC__StreamMetadata *raw) { return block == raw; }
    static bool unequalRef(const T &block, const FLAC__StreamMetadata &raw) { return block != raw; }
    static bool unequal(const T &block, const T &other) { return block != other; }
    static void assign(T &block, FLAC__StreamMetadata *raw, bool copy) { block.assign(raw, copy); }
    static void assignRef(T &block, const FLAC__StreamMetadata &raw) { block = raw; }
    static void assignPtr(T &block, const FLAC__StreamMetadata *raw) { block = raw; }
    static void assignBlock(T &block, const T &other) { block = other; }
    static bool cloneEqual(const T &block) {
        auto *copy = FLAC::Metadata::clone(&block);
        bool equal = dynamic_cast<T *>(copy) && copy->is_valid() && *copy == block;
        delete copy;
        return equal;
    }
};
using StreamInfo = Metadata<FLAC::Metadata::StreamInfo>;
using Padding = Metadata<FLAC::Metadata::Padding>;
using Application = Metadata<FLAC::Metadata::Application>;
using SeekTable = Metadata<FLAC::Metadata::SeekTable>;
using VorbisComment = Metadata<FLAC::Metadata::VorbisComment>;
using CueSheet = Metadata<FLAC::Metadata::CueSheet>;
using Picture = Metadata<FLAC::Metadata::Picture>;
}

inline bool streamMD5Equals(const FLAC::Metadata::StreamInfo &block, const unsigned char *md5) {
    return std::memcmp(block.get_md5sum(), md5, 16) == 0;
}
inline bool applicationEquals(const FLAC::Metadata::Application &block, const unsigned char *id,
                              const unsigned char *data, unsigned length) {
    return block.get_length() == 4 + length && std::memcmp(block.get_id(), id, 4) == 0 &&
           std::memcmp(block.get_data(), data, length) == 0;
}
inline bool rawEntryEquals(const FLAC::Metadata::VorbisComment::Entry &entry, const char *expected) {
    auto value = entry.get_entry();
    return value.length == std::strlen(expected) && std::memcmp(value.entry, expected, value.length) == 0;
}
inline bool entryPartsEqual(const FLAC::Metadata::VorbisComment::Entry &entry,
                            const char *name, const char *value) {
    return std::strcmp(entry.get_field_name(), name) == 0 &&
           entry.get_field_value_length() == std::strlen(value) &&
           std::memcmp(entry.get_field_value(), value, std::strlen(value)) == 0;
}
inline bool trackISRCEquals(const FLAC::Metadata::CueSheet::Track &track, const char *isrc) {
    return std::strcmp(track.get_isrc(), isrc) == 0;
}
inline FLAC::Metadata::CueSheet::Track copyRawTrack(const FLAC::Metadata::CueSheet::Track &track) {
    return FLAC::Metadata::CueSheet::Track(track.get_track());
}

#include "CodecLayers.h"
#include "MetadataFiles.h"
