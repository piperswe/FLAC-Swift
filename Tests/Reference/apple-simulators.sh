#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root"
for platform in 'iphonesimulator ios 15.0 iOS IPHONEOS_DEPLOYMENT_TARGET' 'appletvsimulator tvos 15.0 tvOS TVOS_DEPLOYMENT_TARGET' 'watchsimulator watchos 8.0 watchOS WATCHOS_DEPLOYMENT_TARGET' 'xrsimulator xros 1.0 visionOS XROS_DEPLOYMENT_TARGET'; do
    read -r sdk target floor name setting <<<"$platform"
    settings=(ARCHS=arm64 CODE_SIGNING_ALLOWED=NO)
    if [[ ${FLAC_VERIFY_PLATFORM_FLOORS:-0} == 1 ]]; then settings+=("$setting=$floor"); fi
    swift build -c release --target FLAC --triple "arm64-apple-${target}${floor}-simulator" --sdk "$(xcrun --sdk "$sdk" --show-sdk-path)" --scratch-path ".build/simulator-$sdk" --build-system native
    for product in FLACC FLACXX; do
        (cd Native && xcodebuild -scheme "$product" -configuration Release \
            -destination "generic/platform=$name Simulator" -derivedDataPath "$root/.build/native-xcode-simulators" \
            "${settings[@]}" build)
    done
done
