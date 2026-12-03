// Swift test access to noncopyable iterators, base pointers and owned pointer overloads.
#pragma once
#include <FLAC++/metadata.h>
#include <memory>

namespace inspection {
namespace meta = FLAC::Metadata;

inline bool readTags(const char *path, meta::VorbisComment &value, bool allocated) {
    if (!allocated) return meta::get_tags(path, value);
    meta::VorbisComment *block = nullptr;
    if (!meta::get_tags(path, block)) return false;
    value = *block;
    delete block;
    return true;
}
inline bool readCue(const char *path, meta::CueSheet &value, bool allocated) {
    if (!allocated) return meta::get_cuesheet(path, value);
    meta::CueSheet *block = nullptr;
    if (!meta::get_cuesheet(path, block)) return false;
    value = *block;
    delete block;
    return true;
}
inline bool readPicture(const char *path, meta::Picture &value, bool allocated) {
    auto any = static_cast<FLAC__StreamMetadata_Picture_Type>(-1);
    if (!allocated) return meta::get_picture(path, value, any, nullptr, nullptr, UINT32_MAX, UINT32_MAX, UINT32_MAX, UINT32_MAX);
    meta::Picture *block = nullptr;
    if (!meta::get_picture(path, block, any, nullptr, nullptr, UINT32_MAX, UINT32_MAX, UINT32_MAX, UINT32_MAX)) return false;
    value = *block;
    delete block;
    return true;
}

struct SimpleCursor {
    meta::SimpleIterator *cursor;
    static SimpleCursor make() { return {new meta::SimpleIterator()}; }
    void destroy() const { delete cursor; }
    bool open(const char *path, bool readOnly) const { return cursor->is_valid() && cursor->init(path, readOnly, false); }
    bool writable() const { return cursor->is_writable(); }
    bool next() const { return cursor->next(); }
    bool prev() const { return cursor->prev(); }
    bool last() const { return cursor->is_last(); }
    int64_t offset() const { return cursor->get_block_offset(); }
    bool remove(bool padding) const { return cursor->delete_block(padding); }
    bool setRate(uint32_t rate) const {
        std::unique_ptr<meta::Prototype> block(cursor->get_block());
        auto *info = dynamic_cast<meta::StreamInfo *>(block.get());
        if (!info) return false;
        info->set_sample_rate(rate);
        return cursor->set_block(info, true);
    }
    bool change(meta::Padding &block, bool insert, bool usePadding) const {
        return insert ? cursor->insert_block_after(&block, usePadding) : cursor->set_block(&block, usePadding);
    }
    bool change(meta::Application &block, bool insert, bool usePadding) const {
        return insert ? cursor->insert_block_after(&block, usePadding) : cursor->set_block(&block, usePadding);
    }
    FLAC__StreamMetadata *copyBlock() const {
        std::unique_ptr<meta::Prototype> p(cursor->get_block());
        return p ? FLAC__metadata_object_clone(*p) : nullptr;
    }
};
}
