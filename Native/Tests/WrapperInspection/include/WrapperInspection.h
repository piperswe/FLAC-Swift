// Swift's C++ importer does not expose inherited or lifetime-bound pointer getters.
#pragma once
#include <FLAC++/metadata.h>

inline uint32_t paddingLength(const FLAC::Metadata::Padding &p) { return p.get_length(); }
inline uint32_t applicationLength(const FLAC::Metadata::Application &a) { return a.get_length(); }
inline unsigned firstApplicationByte(const FLAC::Metadata::Application &a) { return a.get_data()[0]; }
