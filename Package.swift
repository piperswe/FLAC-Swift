// swift-tools-version: 6.1
import PackageDescription

let package = Package(
  name: "FLAC",
  platforms: [.macOS(.v12), .iOS(.v15), .tvOS(.v15), .watchOS(.v8), .visionOS(.v1)],
  products: [
    .library(name: "FLAC", targets: ["FLAC"]),
    .executable(name: "flac", targets: ["FLACCommand"]),
    .executable(name: "metaflac", targets: ["metaflac"]),
    .executable(name: "flacdiff", targets: ["flacdiff"]),
    .executable(name: "flactimer", targets: ["flactimer"]),
  ],
  dependencies: [
    .package(
      url: "https://github.com/piperswe/Ogg-Swift.git",
      revision: "7b93ec378653c008db1e2834ccac40e7b03327a9")
  ],
  targets: [
    .target(name: "FLAC", dependencies: [.product(name: "Ogg", package: "Ogg-Swift")]),
    .target(name: "FLACToolSupport", dependencies: ["FLAC"]),
    .executableTarget(name: "FLACCommand", dependencies: ["FLACToolSupport"]),
    .executableTarget(name: "metaflac", dependencies: ["FLACToolSupport"]),
    .executableTarget(name: "flacdiff", dependencies: ["FLAC"]),
    .executableTarget(name: "flactimer"),
    .testTarget(
      name: "FLACTests", dependencies: ["FLAC", "FLACToolSupport"], resources: [.copy("Fixtures")]),
  ]
)
