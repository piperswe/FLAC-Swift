// FILE-backed callbacks for the four encoder layers in test_libFLAC++/encoders.cpp.
#include "CodecLayers.h"

namespace {
class CallbackEncoder final : public FLAC::Encoder::Stream {
    FILE *output;
    bool seekable;
public:
    CallbackEncoder(FILE *file, bool seekable) : output(file), seekable(seekable) {}
private:
    FLAC__StreamEncoderReadStatus read_callback(FLAC__byte *bytes, size_t *count) override {
        if (*count == 0) return FLAC__STREAM_ENCODER_READ_STATUS_ABORT;
        *count = std::fread(bytes, 1, *count, output);
        if (std::ferror(output)) return FLAC__STREAM_ENCODER_READ_STATUS_ABORT;
        return *count ? FLAC__STREAM_ENCODER_READ_STATUS_CONTINUE : FLAC__STREAM_ENCODER_READ_STATUS_END_OF_STREAM;
    }
    FLAC__StreamEncoderWriteStatus write_callback(const FLAC__byte *bytes, size_t count, uint32_t, uint32_t) override {
        return std::fwrite(bytes, 1, count, output) == count ? FLAC__STREAM_ENCODER_WRITE_STATUS_OK : FLAC__STREAM_ENCODER_WRITE_STATUS_FATAL_ERROR;
    }
    FLAC__StreamEncoderSeekStatus seek_callback(FLAC__uint64 offset) override {
        if (!seekable) return FLAC__STREAM_ENCODER_SEEK_STATUS_UNSUPPORTED;
        return fseeko(output, offset, SEEK_SET) == 0 ? FLAC__STREAM_ENCODER_SEEK_STATUS_OK : FLAC__STREAM_ENCODER_SEEK_STATUS_ERROR;
    }
    FLAC__StreamEncoderTellStatus tell_callback(FLAC__uint64 *offset) override {
        if (!seekable) return FLAC__STREAM_ENCODER_TELL_STATUS_UNSUPPORTED;
        auto pos = ftello(output);
        if (pos < 0) return FLAC__STREAM_ENCODER_TELL_STATUS_ERROR;
        *offset = pos;
        return FLAC__STREAM_ENCODER_TELL_STATUS_OK;
    }
};
}

FLAC::Encoder::Stream *makeTestEncoder(TestIOLayer layer, FILE *output) {
    if (layer == TestIOLayer::stream || layer == TestIOLayer::seekable)
        return new CallbackEncoder(output, layer == TestIOLayer::seekable);
    return new FLAC::Encoder::File();
}

void deleteTestEncoder(FLAC::Encoder::Stream *encoder) { delete encoder; }

FLAC__StreamEncoderInitStatus openTestEncoder(FLAC::Encoder::Stream *encoder, TestIOLayer layer,
                                              bool ogg, FILE *output, const char *path) {
    if (layer == TestIOLayer::stream || layer == TestIOLayer::seekable)
        return ogg ? encoder->init_ogg() : encoder->init();
    auto *file = static_cast<FLAC::Encoder::File *>(encoder);
    if (layer == TestIOLayer::file)
        return ogg ? file->init_ogg(output) : file->init(output);
    return ogg ? file->init_ogg(path) : file->init(path);
}
