#!/usr/bin/env bash
# Full local acceptance run on a macOS host with Xcode, CMake, Docker, and Python 3.
set -euo pipefail
dependency_mode=release
include_linux=true
include_upstream=true
for option in "$@"; do
    case "$option" in
        --pinned-ogg) dependency_mode=pinned ;;
        --macos-only) include_linux=false ;;
        --macos-swift) include_linux=false; include_upstream=false ;;
        *) echo "usage: verify.sh [--pinned-ogg] [--macos-only | --macos-swift]" >&2; exit 2 ;;
    esac
done
cd "$(dirname "$0")/../.."
root="$PWD"
scripts="$root/Tests/Reference"
ref="$root/.build/reference"
bash "$scripts/prepare.sh"
export FLAC__TEST_LEVEL=${FLAC__TEST_LEVEL:-2}
export FLAC_SWIFT_TEST_LEVEL="$FLAC__TEST_LEVEL"
swift build -c release
swift build --package-path Native -c release
bin=$(swift build -c release --show-bin-path)
native=$(swift build --package-path Native -c release --show-bin-path)
export FLAC_NATIVE_BIN="$native" FLAC_TEST_LOG_DIR="$root/.build/verification"
mkdir -p "$FLAC_TEST_LOG_DIR"
failed=()
run_check() {
    local name=$1
    shift
    echo "Running $name"
    if "$@" >"$FLAC_TEST_LOG_DIR/$name.log" 2>&1; then echo "PASS $name"; else echo "FAIL $name"; return 1; fi
}
check() { run_check "$@" || failed+=("$1"); }

# SwiftPM tests, original shell drivers and the Linux container have separate
# build/test directories. Keep the benchmark until all three have finished.
if [[ $include_linux == true ]]; then
    run_check linux "$scripts/linux.sh" "$dependency_mode" &
    linux_pid=$!
fi
run_check swift-tests swift test -c release &
swift_pid=$!
if [[ $include_upstream == true ]]; then
    run_check upstream "$scripts/upstream-tools.sh" "$ref/flac-1.5.0" "$ref/cmake" "$bin" libFLAC libFLAC++ grabbag flac metaflac replaygain seeking streams compression &
    upstream_pid=$!
fi
check native-tests swift test --package-path Native -c release
if ! python3 "$scripts/cases.py" "$ref/flac-1.5.0" --level "$FLAC__TEST_LEVEL" --require-complete >"$FLAC_TEST_LOG_DIR/cases.tsv"; then
    failed+=("case-translations")
fi
check native-fixtures shasum -a 256 -c "$scripts/native-fixtures.sha256"
suffix=so
if [[ $(uname -s) == Darwin ]]; then suffix=dylib; fi
check exports python3 "$scripts/symbols.py" Native/Sources/CFLAC/include/FLAC "$native/libFLACC.$suffix"
check native-clients "$scripts/native-clients.sh" "$ref/flac-1.5.0" "$native"
corpus="$root/.build/flac-test-files-aa7b0c6cf32994c106ae517a08134c28a96ff5b2"
check ietf python3 "$scripts/testbench.py" "$bin/flac" "$corpus" \
    --pcm-libraries "$ref/cmake/src/libFLAC/libFLAC.a" "$ref/ogg-build/libogg.a" "$native"
check playback-gain python3 "$scripts/replaygain.py" "$ref/cmake/src/flac/flac" "$bin/flac"
check pipe-encoding python3 "$scripts/pipe-encoding.py" "$ref/cmake/src/flac/flac" "$bin/flac"
check analysis python3 "$scripts/analysis.py" "$ref/cmake/src/flac/flac" "$bin/flac"
check advanced python3 "$scripts/advanced.py" "$ref/cmake/src/flac/flac" "$bin/flac"
check interoperability python3 "$scripts/interoperability.py" "$ref/cmake/src/flac/flac" "$bin/flac" --ietf "$corpus" --pinned-bytes
check simulators "$scripts/apple-simulators.sh"
wait "$swift_pid" || failed+=(swift-tests)
if [[ $include_upstream == true ]]; then wait "$upstream_pid" || failed+=(upstream); fi
if [[ $include_linux == true ]]; then wait "$linux_pid" || failed+=(linux); fi
check benchmark "$scripts/benchmark.sh" "$ref" "$bin/flac"
check downstream-dependency python3 "$scripts/dependency.py" "$dependency_mode"
if (( ${#failed[@]} )); then printf 'Failed: %s\n' "${failed[@]}"; exit 1; fi
