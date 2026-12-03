#pragma once
#include <stdio.h>
#include "FLAC/stream_decoder.h"
#include "FLAC/stream_encoder.h"

static inline FILE *flacSwiftStandardInput(void) { return stdin; }
static inline FILE *flacSwiftStandardOutput(void) { return stdout; }
static inline const char *flacSwiftDecoderStateString(FLAC__StreamDecoderState state) {
    return FLAC__StreamDecoderStateString[state];
}
static inline const char *flacSwiftEncoderStateString(FLAC__StreamEncoderState state) {
    return FLAC__StreamEncoderStateString[state];
}
