# FLAC for Swift

A Swift 6.1 implementation of the FLAC 1.5.0 encoder, decoder and metadata format, with SwiftPM products `FLAC`, `flac`, `metaflac`, `flacdiff` and `flactimer`. The native FLAC bitstream and PCM processing code lives in Swift. Ogg FLAC uses Ogg-Swift 0.1.x. The package lockfiles select [Ogg-Swift 0.1.0](https://github.com/piperswe/Ogg-Swift/releases/tag/0.1.0).

## Milestones

### Codec, tools and bindings

- [x] Pin the FLAC 1.5.0 archive and build the scalar Linux x86-64 reference with Ogg, C++ and threading. [Reference build](Tests/Reference/linux-reference.sh)
- [x] Implement native and Ogg FLAC decoding in Swift, including frame CRCs, stream MD5, incremental input and ordered error recovery.
- [x] Implement compression presets 0–8, fixed and LPC prediction, Rice partitions, stereo assignment, verification and ordered multithreaded encoding.
- [x] Support planar and interleaved PCM, file and callback I/O, explicit finalization, and seeking through native and chained Ogg streams.
- [x] Port the three metadata access levels, including ownership, padding, unknown blocks and edits that preserve encoded audio.
- [x] Port `flac` and `metaflac`, including PCM containers, foreign metadata, sample ranges, cuesheets, pictures, ReplayGain and pipe I/O.
- [x] Port `flacdiff`, `flactimer` and the file examples. Exercise the streaming API from a downstream Swift package. [Examples](Examples)
- [x] Export all 299 public C symbols and run the four original C and C++ file clients through both standalone compilers and SwiftPM. [Native client checks](Tests/Reference/native-clients.sh)

### Compatibility and release verification

- [x] Translate all nine upstream drivers, map 10,995 level-two cases and parameter combinations to Swift tests, and reproduce all 432 generated PCM fixtures. [Case inventory](Tests/Reference/COVERAGE.md)
- [x] Compare frame data and decoded PCM on all 75 valid IETF files, reject the 11 faulty files and compare recovery callbacks on eight damaged streams. [Corpus verification](Tests/Reference/testbench.py)
- [x] Match 387 pinned Linux bitstreams on both desktop architectures and cross-decode the results. Verify 15 advanced encoder settings with one and four workers. [Reference hashes](Tests/Reference/encoder-linux-x86_64.sha256)
- [x] Run the libraries and tools on macOS and Linux. Build the Swift, C and C++ libraries for iOS 15, tvOS 15, watchOS 8 and visionOS 1 simulators. [Platform CI](https://github.com/piperswe/FLAC-Swift/actions/runs/47124731972)
- [x] Measure throughput, peak memory and thread scaling against optimized libFLAC. Optimize PCM checksums, sample conversion and frame assembly, then repeat the byte comparisons. [Measurements](Tests/Reference/PERFORMANCE.md)
- [x] Bound memory use when streaming large PCM inputs on macOS and check encode and decode peak RSS as the input grows. [Pipe regression](Tests/Reference/pipe-encoding.py)
- [x] Scan damaged input for the full frame sync code across chunk boundaries and preserve the upstream recovery callbacks. [Streaming tests](Tests/FLACTests/StreamingTests.swift)
- [x] Build a clean consumer first with the development Ogg revision, then with the published Ogg-Swift 0.1.0 tag. [Dependency verification](Tests/Reference/dependency.py)
- [x] Run the combined level-zero verifier, including all nine original drivers against the Swift-built products on both desktops.
- [ ] Pass the hosted macOS arm64 level-two release run with Ogg-Swift 0.1.0. [Release verification runs](https://github.com/piperswe/FLAC-Swift/actions/workflows/verification.yml)
- [x] Pass the full Linux x86-64 level-two release run with Ogg-Swift 0.1.0. [Linux job](https://github.com/piperswe/FLAC-Swift/actions/runs/47124775033/job/144318042704)
- [x] Finish the default `Tests/Reference/verify.sh` release command with both desktop suites, the benchmark and clean downstream resolution in one run.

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

The fast tests use bundled fixtures. Run `Tests/Reference/verify.sh` on macOS with Xcode, Python 3, CMake, Git and Docker to build the pinned references, fetch the IETF vectors, run the desktop suites, and build the Swift, C and C++ libraries for all four Apple simulators. CI uses Xcode 16.4 to build at the declared deployment floors. Xcode 27 raises its minimum supported watchOS simulator deployment target to 9.0. The release verifier builds a clean downstream consumer and checks that its resolved Ogg revision matches the published version tag. Extended runs download the corpus and the Linux image and can take much longer than `swift test`. The command keeps per-check logs in `.build/verification` and exits with a failure for outstanding parity or release checks. [Desktop performance measurements](Tests/Reference/PERFORMANCE.md) give throughput and peak memory for the release tools.

The manually dispatched [FLAC 1.5.0 verification workflow](https://github.com/piperswe/FLAC-Swift/actions/workflows/verification.yml) runs level two on macOS arm64 and Linux x86-64 with the versioned Ogg dependency. The macOS Swift suite and three groups of original upstream drivers run on separate runners. Each job saves its verification logs as an artifact.

## Licenses

The codec, public headers and C++ wrappers use [Xiph's license](COPYING.Xiph). The command-line tools and grabbag-derived support use the [GPL](COPYING.GPL). ReplayGain analysis and synthesis carry their [LGPL](COPYING.LGPL) notice. The [FDL](COPYING.FDL) covers upstream documentation. The window cosine polynomial uses Arm’s [MIT license](COPYING.Arm). Upstream notices on copied files apply to those files.
