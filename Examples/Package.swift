// swift-tools-version: 6.1
import PackageDescription

let package = Package(
  name: "FLACExamples",
  platforms: [.macOS(.v12), .iOS(.v15), .tvOS(.v15), .watchOS(.v8), .visionOS(.v1)],
  dependencies: [.package(name: "Codec", path: "..")],
  targets: [
    .target(name: "WaveExample", dependencies: [.product(name: "FLAC", package: "Codec")]),
    .executableTarget(name: "encode-file", dependencies: ["WaveExample", .product(name: "FLAC", package: "Codec")]),
    .executableTarget(name: "decode-file", dependencies: ["WaveExample", .product(name: "FLAC", package: "Codec")]),
    .executableTarget(name: "roundtrip", dependencies: [.product(name: "FLAC", package: "Codec")])
  ]
)
