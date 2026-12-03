// swift-tools-version: 6.1
import PackageDescription

let package = Package(
  name: "FLACExamples",
  platforms: [.macOS(.v12), .iOS(.v15), .tvOS(.v15), .watchOS(.v8), .visionOS(.v1)],
  dependencies: [.package(name: "Codec", path: "..")],
  targets: [
    .executableTarget(name: "roundtrip", dependencies: [.product(name: "FLAC", package: "Codec")])
  ]
)
