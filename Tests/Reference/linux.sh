#!/usr/bin/env bash
set -euo pipefail
export FLAC_OGG_CHECK=${1:-pinned}
case "$FLAC_OGG_CHECK" in pinned|release) ;; *) echo "usage: linux.sh [pinned|release]" >&2; exit 2 ;; esac
root=$(cd "$(dirname "$0")/../.." && pwd)
ref="$root/.build/reference"
out="$root/.build/linux-reference"
mkdir -p "$out"
docker run --rm --platform linux/amd64 -e FLAC__TEST_LEVEL -e FLAC_SWIFT_TEST_LEVEL -e FLAC_OGG_CHECK -v "$root:/source:ro" -v "$ref:/inputs:ro" -v "$out:/work" -v "$root/Tests/Reference:/tests:ro" \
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
    # Swift 6.1 Foundation can report EINTR while copying a resource directory on
    # emulated x86-64. Retry only this build error, starting with a fresh bundle.
    build_tests() {
        if swift test -c release --package-path "$1" list > /tmp/test-build.log 2>&1; then return; fi
        cat /tmp/test-build.log >&2
        grep -F "NSUserStringVariant=[\"Copy\"]" /tmp/test-build.log | grep -Fq "Interrupted system call" || return 1
        swift package --package-path "$1" clean
        swift test -c release --package-path "$1" list
    }
    build_tests Native
    swift test -c release --package-path Native --skip-build
    build_tests .
    export LD_LIBRARY_PATH=/work/prefix/lib
    Tests/Reference/linux-upstream.sh /inputs/flac.tar.xz /work/prefix > /work/upstream.log 2>&1 &
    upstream_pid=$!
    swift test -c release --skip-build
    python3 Tests/Reference/symbols.py Native/Sources/CFLAC/include/FLAC Native/.build/release/libFLACC.so
    bash Tests/Reference/native-clients.sh /work/flac-1.5.0 "$PWD/Native/.build/release"
    python3 Tests/Reference/pipe-encoding.py /work/flac-1.5.0/src/flac/flac .build/release/flac
    python3 Tests/Reference/advanced.py /work/flac-1.5.0/src/flac/flac .build/release/flac
    python3 Tests/Reference/replaygain.py /work/flac-1.5.0/src/flac/flac .build/release/flac /source/.build/flac-test-files-aa7b0c6cf32994c106ae517a08134c28a96ff5b2
    python3 Tests/Reference/testbench.py .build/release/flac /source/.build/flac-test-files-aa7b0c6cf32994c106ae517a08134c28a96ff5b2 \
        --pcm-libraries /work/flac-1.5.0/src/libFLAC/.libs/libFLAC.a /work/prefix/lib/libogg.a Native/.build/release
    python3 Tests/Reference/interoperability.py /work/flac-1.5.0/src/flac/flac .build/release/flac
    python3 Tests/Reference/dependency.py "$FLAC_OGG_CHECK"
    upstream_status=0
    wait "$upstream_pid" || upstream_status=$?
    cat /work/upstream.log
    exit "$upstream_status"
'
