#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
ref=${1:?FLAC 1.5.0 source directory}
native=${2:?native package binary directory}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
if [[ $(uname -s) == Darwin ]]; then strip=-Wl,-dead_strip; else strip=-Wl,--gc-sections; fi
for language in c cpp; do
    if [[ $language == c ]]; then compiler=cc; extra=(-std=c11); else compiler=c++; extra=(-std=c++17 -lFLACXX); fi
    for mode in encode decode; do
        "$compiler" "$strip" -include inttypes.h -I"$root/Native/Sources/CFLAC/include" -I"$root/Native/Sources/FLACXX/include" -I"$ref/include" \
            "$ref/examples/$language/$mode/file/main.$language" -L"$native" "${extra[@]}" -lFLACC -Wl,-rpath,"$native" \
            -o "$work/$language-$mode"
    done
    "$work/$language-decode" "$root/Tests/FLACTests/Fixtures/level-5.flac" "$work/source.wav"
    "$work/$language-encode" "$work/source.wav" "$work/encoded.flac"
    "$work/$language-decode" "$work/encoded.flac" "$work/decoded.wav"
    cmp "$work/source.wav" "$work/decoded.wav"
done
