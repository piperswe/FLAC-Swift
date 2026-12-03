# FLAC for Swift

A Swift 6.1 implementation of the FLAC 1.5.0 encoder, decoder and metadata format, with SwiftPM products `FLAC`, `flac`, `metaflac`, `flacdiff` and `flactimer`. The native FLAC bitstream and PCM processing code lives in Swift. Ogg FLAC uses the published [Ogg-Swift repository](https://github.com/piperswe/Ogg-Swift). The manifest currently resolves an immutable revision pending a semantic version tag.

The port is under development. See the [verification inventory](Tests/Reference/COVERAGE.md) for the upstream drivers, compatibility gaps and the distinction between tests run against Xiph's build and tests run against this package.

## Build and use

```sh
swift build -c release
swift test
swift run -c release flac input.wav -o output.flac
swift run -c release flac -d output.flac -o decoded.wav
swift run metaflac --show-md5sum output.flac
swift run --package-path Examples roundtrip
```

The library supports macOS 12, iOS 15, tvOS 15, watchOS 8, visionOS 1 and Linux. The command-line products target desktop hosts.

```swift
import FLAC

let format = try PCMFormat(sampleRate: 48_000, channels: 2, bitsPerSample: 24)
let samples: [Int32] = [-1, 1, -2, 2, -3, 3]
let bytes = try FLACEncoder.encode(samples, format: format)
let recovered = try FLACDecoder.decode(bytes).flatMap(\.samples)
```

For sequential encoding, construct `FLACEncoder` with a throwing write callback, feed planar or interleaved samples and call `finish()`. A seekable destination can also supply `rewriteHeader` to fill in lengths, seek offsets and the PCM MD5. `FLACDecoder` accepts arbitrary byte chunks and emits each frame through a throwing callback. Call `finish()` to detect truncation or a stream checksum mismatch. With `recoverErrors: true`, the `onRecovery` callback reports lost synchronization, bad headers, checksum failures and missing frames during resynchronization. The [round-trip example](Examples/Sources/roundtrip/main.swift) exercises both streaming interfaces from a downstream package. The `encode-file` and `decode-file` examples port the release’s canonical 16-bit stereo WAVE examples. Run either with `swift run --package-path Examples encode-file in.wav out.flac` or `swift run --package-path Examples decode-file in.flac out.wav`.

`FLACMetadata.edit(input:output:_:)` edits native FLAC metadata and copies the existing audio frames. Same-size header replacements can update the source file in place. `FLACMetadata(file:)` reads a header, and `FLACMetadataIterator` offers file-backed navigation and edits. `FLACReader` supports native seek tables and indexes the page granules of chained Ogg files. Its `linkMetadata` gives the format of each link. File and `init(length:readAt:)` readers fetch frames by byte offset. For Ogg they index the logical stream’s page spans on opening, including packets that continue across pages.

## C and C++ clients

Build the separate package with `swift build --package-path Native -c release`. The `FLACC` shared library supplies the C ABI. The `FLACXX` archive supplies the C++ wrapper. Include the public headers under `Native/Sources/CFLAC/include` and `Native/Sources/FLACXX/include`. Link C clients with `-lFLACC` and C++ clients with `-lFLACXX -lFLACC`. SwiftPM C targets can depend on the `FLACC` product from the `Native` package. C++ targets using the wrappers should depend on both `FLACXX` and `FLACC`. The [native client check](Tests/Reference/native-clients.sh) builds and runs all four release examples in a downstream SwiftPM package and with standalone C and C++ compilers.

## Verification

The fast tests use bundled fixtures. Run `Tests/Reference/verify.sh` on macOS with Xcode, Python 3, CMake, Git and Docker to build the pinned references, fetch the IETF vectors, run the desktop suites, and build the Swift, C and C++ libraries for all four Apple simulators. CI uses Xcode 16.4 to build at the declared deployment floors. Xcode 27 raises its minimum supported watchOS simulator deployment target to 9.0. During development, `Tests/Reference/verify.sh --pinned-ogg` checks the consumer against the current Git revision. The release command requires a semantic version. Extended runs download the corpus and the Linux image and can take much longer than `swift test`. The command keeps per-check logs in `.build/verification` and exits with a failure for outstanding parity or release checks. [Desktop performance measurements](Tests/Reference/PERFORMANCE.md) give throughput and peak memory for the release tools.

The manually dispatched [FLAC 1.5.0 verification workflow](https://github.com/piperswe/FLAC-Swift/actions/workflows/verification.yml) runs level two on macOS arm64 and Linux x86-64 with the pinned Ogg dependency. Each job saves its verification logs as an artifact.

## Licenses

The codec, public headers and C++ wrappers use [Xiph's license](COPYING.Xiph). The command-line tools and grabbag-derived support use the [GPL](COPYING.GPL). ReplayGain analysis and synthesis carry their [LGPL](COPYING.LGPL) notice. The [FDL](COPYING.FDL) covers upstream documentation. The window cosine polynomial uses Arm’s [MIT license](COPYING.Arm). Upstream notices on copied files apply to those files.
