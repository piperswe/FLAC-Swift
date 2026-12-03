# Desktop release measurements

The input was the FLAC 1.5.0 generator's `noisy-sine.wav`, 300 seconds of mono 44.1 kHz 16-bit PCM (26,460,068 bytes including the WAVE header). Both command-line programs used preset 5 on the same macOS arm64 host. The reference CMake Release build enabled assembler and multithreading. Each row gives the median wall time of three separate processes and the maximum resident memory among those processes. Other verification jobs were running on the host during sampling.

| Implementation | Operation | Threads | Seconds | PCM MiB/s | Peak RSS MiB |
| --- | --- | ---: | ---: | ---: | ---: |
| libFLAC 1.5.0 | Encode | 1 | 0.1237 | 204.02 | 4.27 |
| libFLAC 1.5.0 | Encode | 4 | 0.0505 | 499.31 | 6.56 |
| libFLAC 1.5.0 | Decode | 1 | 0.1985 | 127.11 | 4.05 |
| Swift | Encode | 1 | 1.1577 | 21.80 | 43.97 |
| Swift | Encode | 4 | 0.5835 | 43.24 | 44.48 |
| Swift | Decode | 1 | 0.6846 | 36.86 | 29.28 |

The first Swift measurement reached 151.77 MiB for single-thread encoding, 155.08 MiB for four-thread encoding and 235.88 MiB for decoding. Streaming the PCM input region into the encoder and writing decoded frames directly to the output file reduced these peaks. Rerun with [benchmark.sh](benchmark.sh) after [preparing the reference](prepare.sh).
