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

## PCM assembly during verification

A two-second sample of the 36-bit sample-count test identified frame decoding as the largest individual cost during verified encoding. On 128 MiB of mono 8-bit silence at 96 kHz with 16,384-sample blocks, three runs of the release CLI gave median times of 2.071 s for verified encoding and 1.154 s for test-mode decoding. Direct conversion of independent mono planes and channel-wise interleaving reduced these to 1.430 s and 0.648 s. Both encoded the same stream as FLAC 1.5.0, including the 65,536-byte default padding for inputs at least twenty minutes long.

A repeat of the 300-second noisy-sine benchmark measured Swift at 26.69 and 61.02 MiB/s for one- and four-thread encoding, with peak RSS of 45.17 and 46.78 MiB. Decode reached 53.53 MiB/s at 29.11 MiB RSS. The optimized C reference measured 189.39, 503.54 and 137.08 MiB/s respectively, with peak RSS of 4.28, 6.58 and 4.03 MiB.

## Desktop comparison after the interoperability checks

This run used an Apple M5 Max, macOS 27.3 and Apple Swift 6.4.4 in release mode. The extended verification jobs ran on separate machines. Both tools processed the same 300-second input at preset 5. Each row reports the median of three runs and the highest peak RSS of those runs.

| Implementation | Operation | Threads | Seconds | PCM MiB/s | Peak RSS MiB |
| --- | --- | ---: | ---: | ---: | ---: |
| libFLAC 1.5.0 | Encode | 1 | 0.1355 | 186.24 | 4.55 |
| libFLAC 1.5.0 | Encode | 4 | 0.0465 | 542.29 | 6.88 |
| libFLAC 1.5.0 | Decode | 1 | 0.1780 | 141.79 | 4.31 |
| Swift | Encode | 1 | 0.8941 | 28.22 | 39.78 |
| Swift | Encode | 4 | 0.3892 | 64.84 | 41.03 |
| Swift | Decode | 1 | 0.4390 | 57.49 | 27.50 |

Four encoder workers increased Swift throughput by 2.30× and libFLAC throughput by 2.91× on this input.

## Release verification with Ogg-Swift 0.1.0

The default level-two verifier repeated the three-run benchmark on the same M5 Max after both desktop test suites finished.

| Implementation | Operation | Threads | Seconds | PCM MiB/s | Peak RSS MiB |
| --- | --- | ---: | ---: | ---: | ---: |
| libFLAC 1.5.0 | Encode | 1 | 0.1246 | 202.59 | 4.56 |
| libFLAC 1.5.0 | Encode | 4 | 0.0450 | 560.58 | 6.83 |
| libFLAC 1.5.0 | Decode | 1 | 0.1801 | 140.10 | 4.33 |
| Swift | Encode | 1 | 0.8866 | 28.46 | 39.70 |
| Swift | Encode | 4 | 0.3756 | 67.18 | 43.12 |
| Swift | Decode | 1 | 0.4449 | 56.72 | 28.16 |

Four encoder workers increased Swift throughput by 2.36× and libFLAC throughput by 2.77× on this input.

## Long PCM pipes on macOS

The original command-line driver streams 64 GiB of 8-bit mono silence at each 36-bit boundary. Foundation retained temporary file buffers across loop iterations on macOS. On the M5 Max, verified encoding with 16,384-sample blocks reached 86 MiB peak RSS for a 64 MiB pipe and 1,106 MiB for a 1 GiB pipe. Draining the autorelease pool after each chunk reduced the peaks to 16 MiB and 22 MiB. The 1 GiB input produced byte-identical FLAC files before and after the change.

The pipe verifier also measures verified encoding and decoding at 16 MiB and 256 MiB. In the regression run, peak RSS grew from 10.58 to 19.78 MiB for encoding and from 7.53 to 7.61 MiB for decoding.

At the largest sample count that fits in STREAMINFO (2³⁶ − 1), the Swift encoder streamed 68,719,476,735 bytes of signed 8-bit mono silence from stdin with verification enabled and 16,384-sample blocks. Peak encoder RSS was 24.80 MiB on the M5 Max. A separate `flac -t` verified the finished file and `metaflac --show-total-samples` reported 68,719,476,735.

## Damaged-stream synchronization

The level-two sine corruption matrix overwrites parts of encoded streams with repeated `0xff` bytes. The decoder previously tried to parse a frame at each of those bytes. A macOS process sample showed XCTest recording the thrown sync errors and bridging them to `NSError`. The isolated test reached 19.4 GiB peak RSS before it was stopped after 68.5 seconds, as measured by `/usr/bin/time -l` on the M5 Max.

Checking the complete 15-bit sync code before invoking the frame parser let the same matrix finish in 190.3 seconds at 75.8 MiB peak RSS. The corpus verifier also matched the release decoder’s ordered recovery callbacks and output frames for all eight damaged inputs.
