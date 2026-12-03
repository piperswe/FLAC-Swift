#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
ref=${1:?FLAC 1.5.0 source directory}
native=${2:?native package binary directory}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
if [[ $(uname -s) == Darwin ]]; then strip=-Wl,-dead_strip; else strip=-Wl,--gc-sections; fi
ln -s "$root" "$work/FLAC-Swift"
package="$work/consumer"
mkdir -p "$package/Sources"
cat > "$package/Package.swift" <<'SWIFT'
// swift-tools-version: 6.1
import PackageDescription
let c: Target.Dependency = .product(name: "FLACC", package: "Bindings")
let cpp: Target.Dependency = .product(name: "FLACXX", package: "Bindings")
let package = Package(name: "FLACConsumer", platforms: [.macOS(.v12)],
    dependencies: [.package(name: "Bindings", path: "../FLAC-Swift/Native")],
    targets: ["encode", "decode"].flatMap { mode -> [Target] in [
        .executableTarget(name: "c-" + mode, dependencies: [c], cSettings: [.define("HAVE_INTTYPES_H")]),
        .executableTarget(name: "cpp-" + mode, dependencies: [cpp, c], cxxSettings: [.define("HAVE_INTTYPES_H")])
    ] }, cxxLanguageStandard: .cxx17)
SWIFT
for language in c cpp; do
    for mode in encode decode; do
        dir="$package/Sources/$language-$mode"
        mkdir -p "$dir/share"
        cp "$ref/include/share/compat.h" "$dir/share/"
        cp "$ref/examples/$language/$mode/file/main.$language" "$dir/"
    done
done
swift build --package-path "$package" -c release
consumer=$(swift build --package-path "$package" -c release --show-bin-path)
for language in c cpp; do
    if [[ $language == c ]]; then compiler=cc; extra=(-std=c11); else compiler=c++; extra=(-std=c++17 -lFLACXX); fi
    for mode in encode decode; do
        "$compiler" "$strip" -include inttypes.h -I"$root/Native/Sources/CFLAC/include" -I"$root/Native/Sources/FLACXX/include" -I"$ref/include" \
            "$ref/examples/$language/$mode/file/main.$language" -L"$native" "${extra[@]}" -lFLACC -Wl,-rpath,"$native" \
            -o "$work/$language-$mode"
    done
    for binaries in "$work" "$consumer"; do
        "$binaries/$language-decode" "$root/Tests/FLACTests/Fixtures/level-5.flac" "$work/source.wav"
        "$binaries/$language-encode" "$work/source.wav" "$work/encoded.flac"
        "$binaries/$language-decode" "$work/encoded.flac" "$work/decoded.wav"
        cmp "$work/source.wav" "$work/decoded.wav"
    done
done
