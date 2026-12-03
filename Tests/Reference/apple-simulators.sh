#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root"
for platform in 'iphonesimulator ios15.0 iOS' 'appletvsimulator tvos15.0 tvOS' 'watchsimulator watchos8.0 watchOS' 'xrsimulator xros1.0 visionOS'; do
    read -r sdk target name <<<"$platform"
    swift build -c release --target FLAC --triple "arm64-apple-${target}-simulator" --sdk "$(xcrun --sdk "$sdk" --show-sdk-path)" --scratch-path ".build/simulator-$sdk" --build-system native
    for product in FLACC FLACXX; do
        (cd Native && xcodebuild -scheme "$product" -configuration Release \
            -destination "generic/platform=$name Simulator" -derivedDataPath "$root/.build/native-xcode-simulators" \
            ARCHS=arm64 CODE_SIGNING_ALLOWED=NO build)
    done
done
