// swift-tools-version: 6.1
import PackageDescription

let package = Package(
  name: "FLACNative",
  platforms: [.macOS(.v12), .iOS(.v15), .tvOS(.v15), .watchOS(.v8), .visionOS(.v1)],
  products: [
    .library(name: "FLACC", type: .dynamic, targets: ["CFLAC", "Exports"]),
    .library(name: "FLACXX", type: .static, targets: ["FLACXX"]),
  ],
  dependencies: [.package(name: "Core", path: "..")],
  targets: [
    .target(name: "CFLAC"),
    .target(name: "CFLACRuntime", dependencies: ["CFLAC"], publicHeadersPath: "."),
    .target(name: "Exports", dependencies: ["CFLACRuntime", "CFLAC", .product(name: "FLAC", package: "Core")]),
    .target(
      name: "FLACXX", dependencies: ["CFLAC"],
      cxxSettings: [.headerSearchPath("."), .define("HAVE_STDINT_H", to: "1")]),
    .target(name: "ReleaseFixtures", dependencies: ["CFLAC", .product(name: "FLAC", package: "Core")], path: "Tests/ReleaseFixtures", resources: [.copy("Fixtures")]),
    .testTarget(
      name: "NativeTests", dependencies: ["CFLAC", "Exports", "ReleaseFixtures", .product(name: "FLAC", package: "Core")]),
    .target(name: "WrapperInspection", dependencies: ["FLACXX"], path: "Tests/WrapperInspection"),
    .testTarget(
      name: "WrapperTests", dependencies: ["FLACXX", "Exports", "WrapperInspection", "ReleaseFixtures"],
      swiftSettings: [.interoperabilityMode(.Cxx)]),
  ],
  cxxLanguageStandard: .cxx17
)
