// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "Nib", platforms: [.macOS(.v26)],
  targets: [
    .target(name: "NibProtocol"),
    .executableTarget(name: "NibHost", dependencies: ["NibProtocol"]),
    .executableTarget(name: "NibApp", dependencies: ["NibProtocol"]),
    .testTarget(name: "NibTests", dependencies: ["NibApp", "NibProtocol"]),
  ])
