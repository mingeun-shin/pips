// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Pips",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Pips"),
        .testTarget(name: "PipsTests", dependencies: ["Pips"]),
    ],
    swiftLanguageModes: [.v5]
)
