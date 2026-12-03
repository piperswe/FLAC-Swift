// Swift accessors for the platform stdio macros.
#include <stdio.h>
static inline FILE *flacSwiftStandardInput(void) { return stdin; }
static inline FILE *flacSwiftStandardOutput(void) { return stdout; }
