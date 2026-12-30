// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BuildTrim",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "BuildTrim", path: "Sources")
    ],
    swiftLanguageModes: [.v5]
)
