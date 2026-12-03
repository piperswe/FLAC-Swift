#!/usr/bin/env bash
# Run inside the pinned amd64 Swift container. Outputs stay under the build directory.
set -eu
cd /work
echo 'f2c1c76592a82ffff8413ba3c4a1299b6c7ab06c734dee03fd88630485c2b920  /inputs/flac.tar.xz' | sha256sum -c -
echo '83e6704730683d004d20e21b8f7f55dcb3383cdf84c0daedf30bde175f774638  /inputs/ogg.tar.gz' | sha256sum -c -
tar xf /inputs/ogg.tar.gz
(cd libogg-1.3.6 && ./configure --prefix=/work/prefix && make -j4 && make install)
tar xf /inputs/flac.tar.xz
cd flac-1.5.0
export LD_LIBRARY_PATH=/work/prefix/lib
export PKG_CONFIG_PATH=/work/prefix/lib/pkgconfig
CC=clang CXX=clang++ CFLAGS='-O2 -ffp-contract=off -fno-vectorize -fno-slp-vectorize' ./configure --with-ogg=/work/prefix --disable-asm-optimizations --disable-avx --disable-shared
grep -q "^#define FLAC__HAS_OGG 1" config.h
make -j6
python3 /tests/corpus.py /work/corpus.pcm
for level in 0 1 2 3 4 5 6 7 8; do
    src/flac/flac -s -f -"$level" --channels=2 --bps=16 --sample-rate=44100 --force-raw-format --endian=little --sign=signed --no-padding --no-seektable /work/corpus.pcm -o "/work/level-$level.flac"
done
(cd /work && sha256sum level-*.flac corpus.pcm > SHA256SUMS)
# The metadata iterator tests remove write access from a file they own. Run
# them as a regular user in a disposable copy of the configured build tree.
if [ "$(id -u)" -eq 0 ]; then
    check_dir=$(mktemp -d)
    trap 'rm -rf "$check_dir"' EXIT
    cp -a . "$check_dir/"
    chown -R nobody "$check_dir"
    runuser -u nobody -- env LD_LIBRARY_PATH="$LD_LIBRARY_PATH" make -C "$check_dir" check
else
    make check
fi
