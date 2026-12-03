// Swift test entry points for C++ virtual callback implementations.
#pragma once
#include <FLAC++/encoder.h>
#include <cstdio>

enum class TestIOLayer { stream, seekable, file, filename };
FLAC::Encoder::Stream *makeTestEncoder(TestIOLayer layer, FILE *output);
void deleteTestEncoder(FLAC::Encoder::Stream *encoder);
FLAC__StreamEncoderInitStatus openTestEncoder(FLAC::Encoder::Stream *encoder, TestIOLayer layer,
                                              bool ogg, FILE *output, const char *path);

// The Swift C++ importer exposes abstract Stream pointers as OpaquePointer.
struct TestEncoderView {
    FLAC::Encoder::Stream *stream;
    bool is_valid() const { return stream->is_valid(); }
    bool set_ogg_serial_number(long n) const { return stream->set_ogg_serial_number(n); }
    bool set_compression_level(uint32_t n) const { return stream->set_compression_level(n); }
#define ENCODER_SETTING(name, type) \
    bool set_##name(type n) const { return stream->set_##name(n); } \
    type get_##name() const { return stream->get_##name(); }
    ENCODER_SETTING(verify, bool)
    ENCODER_SETTING(streamable_subset, bool)
    ENCODER_SETTING(channels, uint32_t)
    ENCODER_SETTING(bits_per_sample, uint32_t)
    ENCODER_SETTING(sample_rate, uint32_t)
    ENCODER_SETTING(blocksize, uint32_t)
    ENCODER_SETTING(do_mid_side_stereo, bool)
    ENCODER_SETTING(loose_mid_side_stereo, bool)
    ENCODER_SETTING(max_lpc_order, uint32_t)
    ENCODER_SETTING(qlp_coeff_precision, uint32_t)
    ENCODER_SETTING(do_qlp_coeff_prec_search, bool)
    ENCODER_SETTING(do_escape_coding, bool)
    ENCODER_SETTING(do_exhaustive_model_search, bool)
    ENCODER_SETTING(min_residual_partition_order, uint32_t)
    ENCODER_SETTING(max_residual_partition_order, uint32_t)
    ENCODER_SETTING(rice_parameter_search_dist, uint32_t)
    ENCODER_SETTING(total_samples_estimate, FLAC__uint64)
    ENCODER_SETTING(limit_min_bitrate, bool)
#undef ENCODER_SETTING
    bool set_metadata(FLAC__StreamMetadata **blocks, uint32_t n) const { return stream->set_metadata(blocks, n); }
    FLAC__StreamEncoderState get_state() const { return stream->get_state(); }
    FLAC__StreamDecoderState get_verify_decoder_state() const { return stream->get_verify_decoder_state(); }
    void get_verify_decoder_error_stats(FLAC__uint64 *pos, uint32_t *frame, uint32_t *channel, uint32_t *sample, FLAC__int32 *expected, FLAC__int32 *got) const {
        stream->get_verify_decoder_error_stats(pos, frame, channel, sample, expected, got);
    }
    bool process(const FLAC__int32 *const planes[], uint32_t n) const { return stream->process(planes, n); }
    bool process_interleaved(const FLAC__int32 *pcm, uint32_t n) const { return stream->process_interleaved(pcm, n); }
    bool finish() const { return stream->finish(); }
};

#include <FLAC++/decoder.h>

struct TestDecoderCallbacks {
    void *context;
    void (*audio)(void *, uint32_t);
    void (*metadata)(void *, const FLAC__StreamMetadata *);
    void (*error)(void *, FLAC__StreamDecoderErrorStatus);
};
FLAC::Decoder::Stream *makeTestDecoder(TestIOLayer layer, FILE *input, TestDecoderCallbacks callbacks);
void deleteTestDecoder(FLAC::Decoder::Stream *decoder);
FLAC__StreamDecoderInitStatus openTestDecoder(FLAC::Decoder::Stream *decoder, TestIOLayer layer,
                                              bool ogg, FILE *input, const char *path);
struct TestDecoderView {
    FLAC::Decoder::Stream *stream;
#define DECODER_CALL(result, name) result name() const { return stream->name(); }
    DECODER_CALL(bool, is_valid)
    DECODER_CALL(bool, get_md5_checking)
    DECODER_CALL(bool, reset)
    DECODER_CALL(bool, flush)
    DECODER_CALL(bool, finish)
    DECODER_CALL(bool, finish_link)
    DECODER_CALL(bool, skip_single_link)
    DECODER_CALL(bool, skip_single_frame)
    DECODER_CALL(bool, process_single)
    DECODER_CALL(bool, process_until_end_of_stream)
    DECODER_CALL(bool, process_until_end_of_metadata)
    DECODER_CALL(bool, process_until_end_of_link)
    DECODER_CALL(FLAC__StreamDecoderState, get_state)
    DECODER_CALL(FLAC__ChannelAssignment, get_channel_assignment)
    DECODER_CALL(uint32_t, get_channels)
    DECODER_CALL(uint32_t, get_bits_per_sample)
    DECODER_CALL(uint32_t, get_sample_rate)
    DECODER_CALL(uint32_t, get_blocksize)
    DECODER_CALL(bool, set_metadata_respond_all)
    DECODER_CALL(bool, set_metadata_ignore_all)
#undef DECODER_CALL
#define DECODER_ARG(result, name, type) result name(type n) const { return stream->name(n); }
    DECODER_ARG(bool, set_decode_chained_stream, bool)
    DECODER_ARG(bool, set_md5_checking, bool)
    DECODER_ARG(bool, set_ogg_serial_number, long)
    DECODER_ARG(bool, seek_absolute, FLAC__uint64)
    DECODER_ARG(int32_t, get_link_lengths, FLAC__uint64 **)
    DECODER_ARG(bool, set_metadata_respond, FLAC__MetadataType)
    DECODER_ARG(bool, set_metadata_ignore, FLAC__MetadataType)
    DECODER_ARG(bool, set_metadata_respond_application, const FLAC__byte *)
    DECODER_ARG(bool, set_metadata_ignore_application, const FLAC__byte *)
#undef DECODER_ARG
};
