// swift-tools-version: 6.0
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
  name: "Umbrella",
  platforms: [
    .iOS(.v17),
    .macOS(.v14)
  ],
  products: [
  ],
  dependencies: [
    .package(path: "../../"),
  ],
  targets: [
  ]
)
