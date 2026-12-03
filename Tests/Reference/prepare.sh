#!/usr/bin/env bash
# Build the desktop reference and obtain the exact test corpus.
set -euo pipefail
if [[ $# -gt 1 || ( $# -eq 1 && $1 != --inputs-only ) ]]; then echo "usage: prepare.sh [--inputs-only]" >&2; exit 2; fi
root=$(cd "$(dirname "$0")/../.." && pwd)
ref="$root/.build/reference"
mkdir -p "$ref"
cd "$ref"
fetch() {
    if [[ ! -f "$2" ]]; then curl -fL --retry 3 "$1" -o "$2.download"; mv "$2.download" "$2"; fi
    echo "$3  $2" | shasum -a 256 -c -
}
fetch https://github.com/xiph/flac/releases/download/1.5.0/flac-1.5.0.tar.xz flac.tar.xz f2c1c76592a82ffff8413ba3c4a1299b6c7ab06c734dee03fd88630485c2b920
fetch https://downloads.xiph.org/releases/ogg/libogg-1.3.6.tar.gz ogg.tar.gz 83e6704730683d004d20e21b8f7f55dcb3383cdf84c0daedf30bde175f774638
rev=aa7b0c6cf32994c106ae517a08134c28a96ff5b2
cd "$root/.build"
if [[ ! -d flac-test-files-$rev ]]; then
    curl -fL --retry 3 "https://codeload.github.com/ietf-wg-cellar/flac-test-files/tar.gz/$rev" -o testbench.tar.gz
    echo "36de2310155b4084011fbd56f24603dfef91a26c5433e3f92bd21995b45089c3  testbench.tar.gz" | shasum -a 256 -c -
    tar xzf testbench.tar.gz
fi
if [[ ${1:-} == --inputs-only ]]; then exit 0; fi
cd "$ref"
[[ -d flac-1.5.0 ]] || tar xf flac.tar.xz
[[ -d libogg-1.3.6 ]] || tar xf ogg.tar.gz
cmake -S libogg-1.3.6 -B ogg-build -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$ref/prefix"
cmake --build ogg-build --parallel 4
cmake --install ogg-build
cmake -S flac-1.5.0 -B cmake -G 'Unix Makefiles' -DCMAKE_PREFIX_PATH="$ref/prefix" -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=ON -DBUILD_CXXLIBS=ON -DENABLE_MULTITHREADING=ON -DWITH_OGG=ON -DWITH_ASM=OFF
grep -q '^#define OGG_FOUND 1' cmake/config.h
cmake --build cmake --parallel 4
ctest --test-dir cmake --output-on-failure
