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
