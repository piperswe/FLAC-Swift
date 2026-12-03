/* Emit each decoded frame's format and planar signed PCM through the public C API. */
#include <FLAC/stream_decoder.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

struct decode_status {
    int failed;
    int allow_leading_junk;
    int saw_frame;
    int trace;
};

static int write_decoder_status(const FLAC__StreamDecoder *decoder)
{
    FLAC__uint64 offset = 0;
    const uint32_t status[] = {
        FLAC__stream_decoder_get_state(decoder), FLAC__stream_decoder_get_channels(decoder),
        FLAC__stream_decoder_get_channel_assignment(decoder), FLAC__stream_decoder_get_bits_per_sample(decoder),
        FLAC__stream_decoder_get_sample_rate(decoder), FLAC__stream_decoder_get_blocksize(decoder),
        FLAC__stream_decoder_get_decode_position(decoder, &offset)
    };
    const FLAC__uint64 samples = FLAC__stream_decoder_get_total_samples(decoder);
    return fwrite(status, sizeof(status), 1, stdout) == 1 && fwrite(&offset, sizeof(offset), 1, stdout) == 1
        && fwrite(&samples, sizeof(samples), 1, stdout) == 1;
}

static void metadata_callback(const FLAC__StreamDecoder *decoder, const FLAC__StreamMetadata *block, void *context)
{
    const uint32_t header[] = { UINT32_MAX - 3, block->type, block->length, block->is_last };
    if (fwrite(header, sizeof(header), 1, stdout) != 1 || !write_decoder_status(decoder))
        ((struct decode_status *)context)->failed = 1;
}

static FLAC__StreamDecoderWriteStatus write_frame(const FLAC__StreamDecoder *decoder,
    const FLAC__Frame *frame, const FLAC__int32 *const channels[], void *context)
{
    if (!write_decoder_status(decoder))
        return FLAC__STREAM_DECODER_WRITE_STATUS_ABORT;
    ((struct decode_status *)context)->saw_frame = 1;
    const uint32_t format[] = { frame->header.blocksize, frame->header.sample_rate,
        frame->header.channels, frame->header.bits_per_sample, frame->header.channel_assignment, frame->header.number_type };
    uint64_t number = frame->header.number_type == FLAC__FRAME_NUMBER_TYPE_FRAME_NUMBER
        ? frame->header.number.frame_number : frame->header.number.sample_number;
    if (fwrite(format, sizeof(format), 1, stdout) != 1 || fwrite(&number, sizeof(number), 1, stdout) != 1)
        return FLAC__STREAM_DECODER_WRITE_STATUS_ABORT;
    for (uint32_t i = 0; i < frame->header.channels; ++i) {
        if (fwrite(channels[i], sizeof(*channels[i]), frame->header.blocksize, stdout) != frame->header.blocksize)
            return FLAC__STREAM_DECODER_WRITE_STATUS_ABORT;
    }
    return FLAC__STREAM_DECODER_WRITE_STATUS_CONTINUE;
}

static void error_callback(const FLAC__StreamDecoder *decoder, FLAC__StreamDecoderErrorStatus status,
    void *context)
{
    (void)decoder;
    struct decode_status *result = context;
    if (result->trace) {
        const uint32_t event[] = { UINT32_MAX, status };
        if (fwrite(event, sizeof(event), 1, stdout) != 1)
            result->failed = 1;
        return;
    }
    if (result->allow_leading_junk && !result->saw_frame && status == FLAC__STREAM_DECODER_ERROR_STATUS_LOST_SYNC)
        return;
    result->failed = 1;
    fprintf(stderr, "%s\n", FLAC__StreamDecoderErrorStatusString[status]);
}

int main(int argc, char **argv)
{
    if (argc != 2 && argc != 3)
        return 2;
    FLAC__StreamDecoder *decoder = FLAC__stream_decoder_new();
    if (!decoder)
        return 1;
    struct decode_status result = { 0, argc == 3 && strcmp(argv[2], "--allow-leading-junk") == 0,
        0, argc == 3 && strcmp(argv[2], "--trace-recovery") == 0 };
    FLAC__stream_decoder_set_md5_checking(decoder, true);
    FLAC__stream_decoder_set_metadata_respond_all(decoder);
    if (FLAC__stream_decoder_init_file(decoder, argv[1], write_frame, metadata_callback, error_callback, &result)
        != FLAC__STREAM_DECODER_INIT_STATUS_OK)
        result.failed = 1;
    else {
        int metadata = FLAC__stream_decoder_process_until_end_of_metadata(decoder);
        FLAC__uint64 position = 0;
        uint32_t phase[] = { UINT32_MAX - 2, metadata, FLAC__stream_decoder_get_state(decoder),
            FLAC__stream_decoder_get_decode_position(decoder, &position) };
        if (fwrite(phase, sizeof(phase), 1, stdout) != 1 || fwrite(&position, sizeof(position), 1, stdout) != 1)
            result.failed = 1;
        int processed = FLAC__stream_decoder_process_until_end_of_stream(decoder);
        int state = FLAC__stream_decoder_get_state(decoder);
        int finished = FLAC__stream_decoder_finish(decoder);
        if (result.trace) {
            const uint32_t final[] = { UINT32_MAX - 1, processed, state, finished };
            if (fwrite(final, sizeof(final), 1, stdout) != 1)
                result.failed = 1;
        } else if (!processed || !finished)
            result.failed = 1;
    }
    FLAC__stream_decoder_delete(decoder);
    return result.failed || fflush(stdout) != 0;
}
