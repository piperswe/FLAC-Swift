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

## PCM checksum

Packing PCM in batches lets the checksum transform read 64-byte blocks directly. On the same arm64 host, two runs over 8,388,608 interleaved samples took 0.069 s, 0.128–0.130 s, 0.190–0.206 s and 0.255–0.262 s for 8-, 16-, 24- and 32-bit inputs before batching. After batching they took 0.036 s, 0.068–0.069 s, 0.098–0.099 s and 0.125–0.131 s. Both versions used Swift's release optimizer and produced identical digests.

A repeat of the complete CLI benchmark during parallel verification measured Swift at 20.88 and 27.51 MiB/s for one- and four-thread encoding, and 35.71 MiB/s for decoding. The reference measured 140.29, 368.61 and 102.07 MiB/s in that run. Host load varied between benchmark runs. The pinned Linux reference still matched all 36 preset cases and all nine advanced configurations byte for byte.

## Raw sample conversion and high-resolution prediction

After the high-resolution predictor changes, the same three-run arm64 CLI benchmark measured the following values. The 216 scalar Linux comparisons passed for encoded bytes and bidirectional PCM, including wide stereo and stepped signals.

| Implementation | Operation | Threads | Seconds | PCM MiB/s | Peak RSS MiB |
| --- | --- | ---: | ---: | ---: | ---: |
| libFLAC 1.5.0 | Encode | 1 | 0.1145 | 220.41 | 4.28 |
| libFLAC 1.5.0 | Encode | 4 | 0.0426 | 592.20 | 6.58 |
| libFLAC 1.5.0 | Decode | 1 | 0.1649 | 153.02 | 4.05 |
| Swift | Encode | 1 | 0.8598 | 29.35 | 42.25 |
| Swift | Encode | 4 | 0.3903 | 64.65 | 43.83 |
| Swift | Decode | 1 | 0.4732 | 53.33 | 28.86 |

A separate release microbenchmark converted 33,554,432 samples per width in 32,768-sample batches, alternating signedness and byte order. Direct sample loads reduced the 8-bit time from 0.084 to 0.060 seconds, 16-bit from 0.112 to 0.070, 24-bit from 0.135 to 0.071 and 32-bit from 0.156 to 0.070. The sampled output sums matched for all four widths.
