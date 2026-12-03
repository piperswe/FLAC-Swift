#!/usr/bin/env bash
# Relink the original cases on Linux, with a regular user for permission/ownership tests.
set -euo pipefail
archive=${1:?release archive}
prefix=${2:?libogg prefix}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
tar -xf "$archive" -C "$work"
src="$work/flac-1.5.0"
cmake -S "$src" -B "$work/cmake" -G 'Unix Makefiles' -DCMAKE_BUILD_TYPE=Release -DCMAKE_PREFIX_PATH="$prefix" -DWITH_OGG=ON -DWITH_ASM=OFF -DBUILD_TESTING=ON
cmake --build "$work/cmake" --parallel 4 --target test_libFLAC test_libFLAC++ test_streams test_cuesheet test_picture test_seeking
args=(Tests/Reference/upstream-tools.sh "$src" "$work/cmake" "$PWD/.build/release" libFLAC libFLAC++ grabbag flac metaflac replaygain seeking streams compression)
if [[ $(id -u) == 0 ]]; then
    chmod 755 "$work"
    runuser -u nobody -- env FLAC_NATIVE_BIN="$PWD/Native/.build/release" LD_LIBRARY_PATH="$prefix/lib" FLAC__TEST_LEVEL="${FLAC__TEST_LEVEL:-1}" "${args[@]}"
else
    FLAC_NATIVE_BIN="$PWD/Native/.build/release" "${args[@]}"
fi
