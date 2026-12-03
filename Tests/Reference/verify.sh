#!/usr/bin/env bash
# Full local acceptance run on a macOS host with Xcode, CMake, Docker, and Python 3.
set -euo pipefail
cd "$(dirname "$0")/../.."
root="$PWD"
scripts="$root/Tests/Reference"
ref="$root/.build/reference"
bash "$scripts/prepare.sh"
export FLAC__TEST_LEVEL=${FLAC__TEST_LEVEL:-2}
export FLAC_SWIFT_TEST_LEVEL="$FLAC__TEST_LEVEL"
swift test -c release
swift test --package-path Native -c release
bin=$(swift build -c release --show-bin-path)
native=$(swift build --package-path Native -c release --show-bin-path)
export FLAC_NATIVE_BIN="$native" FLAC_TEST_LOG_DIR="$root/.build/verification"
mkdir -p "$FLAC_TEST_LOG_DIR"
failed=()
check() {
    local name=$1
    shift
    echo "Running $name"
    if "$@" >"$FLAC_TEST_LOG_DIR/$name.log" 2>&1; then echo "PASS $name"; else failed+=("$name"); echo "FAIL $name"; fi
}
if ! python3 "$scripts/cases.py" "$ref/flac-1.5.0" --level "$FLAC__TEST_LEVEL" --require-complete >"$FLAC_TEST_LOG_DIR/cases.tsv"; then
    failed+=("case-translations")
fi
check native-fixtures shasum -a 256 -c "$scripts/native-fixtures.sha256"
check consumer swift run --package-path Examples --scratch-path "$(mktemp -d)/build" -c release roundtrip
suffix=so
if [[ $(uname -s) == Darwin ]]; then suffix=dylib; fi
check exports python3 "$scripts/symbols.py" Native/Sources/CFLAC/include/FLAC "$native/libFLACC.$suffix"
check native-clients "$scripts/native-clients.sh" "$ref/flac-1.5.0" "$native"
check ietf python3 "$scripts/testbench.py" "$bin/flac" .build/flac-test-files-aa7b0c6cf32994c106ae517a08134c28a96ff5b2
check playback-gain python3 "$scripts/replaygain.py" "$ref/cmake/src/flac/flac" "$bin/flac"
check pipe-encoding python3 "$scripts/pipe-encoding.py" "$ref/cmake/src/flac/flac" "$bin/flac"
check analysis python3 "$scripts/analysis.py" "$ref/cmake/src/flac/flac" "$bin/flac"
check advanced python3 "$scripts/advanced.py" "$ref/cmake/src/flac/flac" "$bin/flac"
check upstream "$scripts/upstream-tools.sh" "$ref/flac-1.5.0" "$ref/cmake" "$bin" libFLAC libFLAC++ grabbag flac metaflac replaygain seeking streams compression
check simulators "$scripts/apple-simulators.sh"
check linux "$scripts/linux.sh"
check benchmark "$scripts/benchmark.sh" "$ref" "$bin/flac"
check versioned-dependency python3 -c '
import json, subprocess
with open("Examples/Package.resolved") as f:
    pin = next(p for p in json.load(f)["pins"] if p["identity"] == "ogg-swift")
assert pin["state"].get("version"), "Ogg dependency has no released version in the consumer lockfile"
subprocess.run(["git","ls-remote","--exit-code","--tags",pin["location"],"refs/tags/" + pin["state"]["version"],"refs/tags/v" + pin["state"]["version"]],check=True)'
if (( ${#failed[@]} )); then printf 'Failed: %s\n' "${failed[@]}"; exit 1; fi
