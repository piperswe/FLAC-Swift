#!/usr/bin/env bash
set -euo pipefail
ref=${1:?reference work directory}
swift_flac=${2:?release Swift flac executable}
cmake -S "$ref/flac-1.5.0" -B "$ref/perf" -DCMAKE_PREFIX_PATH="$ref/prefix" -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF -DWITH_ASM=ON -DENABLE_MULTITHREADING=ON
cmake --build "$ref/perf" --target flacapp --parallel 4
python3 "$(dirname "$0")/benchmark.py" "$ref/perf/src/flac/flac" "$swift_flac" "$ref/cmake/test/noisy-sine.wav"
