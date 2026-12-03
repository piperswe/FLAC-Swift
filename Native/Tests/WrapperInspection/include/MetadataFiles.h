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

namespace inspection {
struct ChainView {
    meta::Chain *chain;
    static ChainView make() { return {new meta::Chain()}; }
    void destroy() const { delete chain; }
    bool valid() const { return chain->is_valid(); }
    bool read(const char *path, bool ogg) const { return chain->read(path, ogg); }
    bool readIO(FLAC__IOHandle input, FLAC__IOCallbacks cb, bool ogg) const { return chain->read(input, cb, ogg); }
    bool temp(bool padding) const { return chain->check_if_tempfile_needed(padding); }
    bool write(bool padding, bool preserve) const { return chain->write(padding, preserve); }
    bool writeNew(const char *path, bool padding) const { return chain->write(path, padding); }
    bool writeIO(bool padding, FLAC__IOHandle io, FLAC__IOCallbacks cb) const { return chain->write(padding, io, cb); }
    bool writeTemp(bool padding, FLAC__IOHandle in, FLAC__IOHandle out, FLAC__IOCallbacks cb) const {
        return chain->write(padding, in, cb, out, cb);
    }
    FLAC__Metadata_ChainStatus status() const { return chain->status(); }
    void merge() const { chain->merge_padding(); }
    void sort() const { chain->sort_padding(); }
};

struct ChainCursor {
    meta::Iterator *it;
    static ChainCursor make() { return {new meta::Iterator()}; }
    bool valid() const { return it->is_valid(); }
    void destroy() const { delete it; }
    void start(ChainView chain) const { it->init(*chain.chain); }
    bool next() const { return it->next(); }
    bool prev() const { return it->prev(); }
    const FLAC__StreamMetadata *block() const {
        std::unique_ptr<meta::Prototype> block(it->get_block());
        // The chain owns the raw block. The C++ reference wrapper is deleted after access.
        return block ? static_cast<const FLAC__StreamMetadata *>(*block) : nullptr;
    }
    bool setRate(uint32_t rate) const {
        std::unique_ptr<meta::Prototype> block(it->get_block());
        auto *info = dynamic_cast<meta::StreamInfo *>(block.get());
        if (!info) return false;
        info->set_sample_rate(rate);
        return true;
    }
    bool application(const FLAC__byte *bytes, uint32_t size) const {
        std::unique_ptr<meta::Prototype> block(it->get_block());
        std::unique_ptr<meta::Application> app;
        if (block->get_type() == FLAC__METADATA_TYPE_APPLICATION)
            app.reset(dynamic_cast<meta::Application *>(meta::clone(block.get())));
        else {
            app.reset(new meta::Application());
            app->set_id(reinterpret_cast<const FLAC__byte *>("duh"));
        }
        if (!app || !app->set_data(bytes, size) || !it->set_block(app.get())) return false;
        app.release(); // Iterator takes the object on success.
        return true;
    }
    bool insertPadding(uint32_t length, bool after) const {
        auto *block = new meta::Padding();
        block->set_length(length);
        bool ok = after ? it->insert_block_after(block) : it->insert_block_before(block);
        if (!ok) delete block;
        return ok;
    }
    bool remove(bool replace) const { return it->delete_block(replace); }
};
}
