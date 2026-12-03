#!/usr/bin/env bash
# Execute the release shell drivers against the supplied Swift tools in disposable directories.
set -euo pipefail
ref=${1:?release source}; build=${2:?configured reference CMake build}; bin=${3:?Swift binaries}
shift 3
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/bin"
for name in flac metaflac; do ln -s "$bin/$name" "$work/bin/$name"; done
ln -s "$build/src/test_streams/test_streams" "$work/bin/test_streams"
for suite in "$@"; do
    case "$suite" in
        seeking|libFLAC|libFLAC++) clients=("$suite");;
        grabbag) clients=(picture cuesheet);;
        *) continue;;
    esac
    python3 "$(dirname "$0")/native-drivers.py" "$build" "${FLAC_NATIVE_BIN:-$PWD/Native/.build/release}" --bin-dir "$work/bin" "${clients[@]}"
done
export PATH="$work/bin:/usr/bin:/bin"
export FLAC__TEST_LEVEL=${FLAC__TEST_LEVEL:-1}
result=0
for suite in "$@"; do
    dir="$work/$suite/test"
    mkdir -p "$dir"
    cp -R "$ref/test/." "$dir/"
    sed "s|^top_srcdir=.*|top_srcdir='$work/$suite'|" "$build/test/common.sh" > "$dir/common.sh"
    if (cd "$dir" && test_streams >/dev/null && sh "$ref/test/test_$suite.sh"); then
        echo "PASS $suite"
    else
        if [[ -n "${FLAC_TEST_LOG_DIR:-}" ]]; then
            mkdir -p "$FLAC_TEST_LOG_DIR/$suite"
            for f in "$dir"/metaflac-test-files/out.meta "$dir"/*.diff "$dir"/*.log; do
                [[ ! -f "$f" ]] || cp "$f" "$FLAC_TEST_LOG_DIR/$suite/"
            done
        fi
        echo "FAIL $suite" >&2
        result=1
    fi
done
exit "$result"
