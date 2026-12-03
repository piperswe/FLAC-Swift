#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
ref="$root/.build/reference"
out="$root/.build/linux-reference"
mkdir -p "$out"
docker run --rm --platform linux/amd64 -e FLAC__TEST_LEVEL -e FLAC_SWIFT_TEST_LEVEL -v "$root:/source:ro" -v "$ref:/inputs:ro" -v "$out:/work" -v "$root/Tests/Reference:/tests:ro" \
    swift@sha256:e38e277944fab5b019177455679ffc4fdb2b19dd7eecf37698e5b6c5e58a1710 bash -ec '
    apt-get update -qq
    apt-get install -y --no-install-recommends make g++ python3 pkg-config xz-utils cmake oggz-tools vorbis-tools
    bash /tests/linux-reference.sh
    cd /work
    diff -u /tests/linux-x86_64.sha256 SHA256SUMS
    mkdir -p /tmp/package
    cd /source
    tar --exclude=.build --exclude=.swiftpm --exclude=.git -cf - . | tar -xf - -C /tmp/package
    cd /tmp/package
    swift test -c release
    swift test -c release --package-path Native
    export LD_LIBRARY_PATH=/work/prefix/lib
    bash Tests/Reference/native-clients.sh /work/flac-1.5.0 "$PWD/Native/.build/release"
    python3 Tests/Reference/pipe-encoding.py /work/flac-1.5.0/src/flac/flac .build/release/flac
    python3 Tests/Reference/advanced.py /work/flac-1.5.0/src/flac/flac .build/release/flac
    python3 Tests/Reference/replaygain.py /work/flac-1.5.0/src/flac/flac .build/release/flac /source/.build/flac-test-files-aa7b0c6cf32994c106ae517a08134c28a96ff5b2
    python3 Tests/Reference/testbench.py .build/release/flac /source/.build/flac-test-files-aa7b0c6cf32994c106ae517a08134c28a96ff5b2 \
        --pcm-libraries /work/flac-1.5.0/src/libFLAC/.libs/libFLAC.a /work/prefix/lib/libogg.a Native/.build/release
    python3 Tests/Reference/interoperability.py /work/flac-1.5.0/src/flac/flac .build/release/flac
    Tests/Reference/linux-upstream.sh /inputs/flac.tar.xz /work/prefix
'
