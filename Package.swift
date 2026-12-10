// swift-tools-version: 6.0
import PackageDescription

// NOTE: `url` + `checksum` below are rewritten by the release workflow
// (.github/workflows/release.yml) on each release. Local development and tests
// use swift/Sudachi/Package.swift, which links the locally built
// build/Sudachi.xcframework instead.
let package = Package(
    name: "sudachi-swift",
    platforms: [
        .iOS(.v17),
        .visionOS(.v1),
        .macOS(.v14),
        .tvOS(.v17),
    ],
    products: [
        .library(name: "Sudachi", targets: ["Sudachi"]),
    ],
    targets: [
        .binaryTarget(
            name: "sudachi_swiftFFI",
            url: "https://github.com/searlsco/sudachi-swift/releases/download/v0.5.0/Sudachi.xcframework.zip",
            checksum: "577a573c8181cd31225eb4d51c9e9654e844c70eadc0a5af1034400212190407"
        ),
        .target(
            name: "Sudachi",
            dependencies: ["sudachi_swiftFFI"],
            path: "swift/Sudachi/Sources/Sudachi"
        ),
        .testTarget(
            name: "SudachiTests",
            dependencies: ["Sudachi"],
            path: "swift/Sudachi/Tests/SudachiTests"
        ),
    ]
)
