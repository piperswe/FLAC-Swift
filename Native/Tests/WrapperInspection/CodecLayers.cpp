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

namespace {
template<class Base> class ObservedDecoder : public Base {
    TestDecoderCallbacks callbacks;
public:
    explicit ObservedDecoder(TestDecoderCallbacks callbacks) : callbacks(callbacks) {}
private:
    FLAC__StreamDecoderWriteStatus write_callback(const FLAC__Frame *frame, const FLAC__int32 * const pcm[]) override {
        if (!pcm || !pcm[0]) return FLAC__STREAM_DECODER_WRITE_STATUS_ABORT;
        callbacks.audio(callbacks.context, frame->header.blocksize);
        return FLAC__STREAM_DECODER_WRITE_STATUS_CONTINUE;
    }
    void metadata_callback(const FLAC__StreamMetadata *block) override { callbacks.metadata(callbacks.context, block); }
    void error_callback(FLAC__StreamDecoderErrorStatus error) override { callbacks.error(callbacks.context, error); }
};

class CallbackDecoder final : public ObservedDecoder<FLAC::Decoder::Stream> {
    FILE *input;
    bool seekable;
public:
    CallbackDecoder(FILE *input, bool seekable, TestDecoderCallbacks callbacks)
        : ObservedDecoder(callbacks), input(input), seekable(seekable) {}
private:
    FLAC__StreamDecoderReadStatus read_callback(FLAC__byte *buffer, size_t *count) override {
        if (!*count) return FLAC__STREAM_DECODER_READ_STATUS_ABORT;
        *count = std::fread(buffer, 1, *count, input);
        if (std::ferror(input)) return FLAC__STREAM_DECODER_READ_STATUS_ABORT;
        return *count ? FLAC__STREAM_DECODER_READ_STATUS_CONTINUE : FLAC__STREAM_DECODER_READ_STATUS_END_OF_STREAM;
    }
    FLAC__StreamDecoderSeekStatus seek_callback(FLAC__uint64 offset) override {
        if (!seekable) return FLAC__STREAM_DECODER_SEEK_STATUS_UNSUPPORTED;
        return fseeko(input, offset, SEEK_SET) ? FLAC__STREAM_DECODER_SEEK_STATUS_ERROR : FLAC__STREAM_DECODER_SEEK_STATUS_OK;
    }
    FLAC__StreamDecoderTellStatus tell_callback(FLAC__uint64 *position) override {
        if (!seekable) return FLAC__STREAM_DECODER_TELL_STATUS_UNSUPPORTED;
        const auto offset = ftello(input);
        if (offset < 0) return FLAC__STREAM_DECODER_TELL_STATUS_ERROR;
        *position = offset;
        return FLAC__STREAM_DECODER_TELL_STATUS_OK;
    }
    FLAC__StreamDecoderLengthStatus length_callback(FLAC__uint64 *length) override {
        if (!seekable) return FLAC__STREAM_DECODER_LENGTH_STATUS_UNSUPPORTED;
        const auto pos = ftello(input);
        if (pos < 0 || fseeko(input, 0, SEEK_END)) return FLAC__STREAM_DECODER_LENGTH_STATUS_ERROR;
        const auto end = ftello(input);
        if (fseeko(input, pos, SEEK_SET) || end < 0) return FLAC__STREAM_DECODER_LENGTH_STATUS_ERROR;
        *length = end;
        return FLAC__STREAM_DECODER_LENGTH_STATUS_OK;
    }
    bool eof_callback() override { return seekable && std::feof(input); }
};
}

FLAC::Decoder::Stream *makeTestDecoder(TestIOLayer layer, FILE *input, TestDecoderCallbacks callbacks) {
    if (layer == TestIOLayer::stream || layer == TestIOLayer::seekable)
        return new CallbackDecoder(input, layer == TestIOLayer::seekable, callbacks);
    return new ObservedDecoder<FLAC::Decoder::File>(callbacks);
}
void deleteTestDecoder(FLAC::Decoder::Stream *decoder) { delete decoder; }
FLAC__StreamDecoderInitStatus openTestDecoder(FLAC::Decoder::Stream *decoder, TestIOLayer layer,
                                              bool ogg, FILE *input, const char *path) {
    if (layer == TestIOLayer::stream || layer == TestIOLayer::seekable)
        return ogg ? decoder->init_ogg() : decoder->init();
    auto *file = static_cast<FLAC::Decoder::File *>(decoder);
    if (layer == TestIOLayer::file)
        return ogg ? file->init_ogg(input) : file->init(input);
    return ogg ? file->init_ogg(path) : file->init(path);
}
