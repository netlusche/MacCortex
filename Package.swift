// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacCortex",
    defaultLocalization: "de",
    platforms: [
        .macOS(.v14)
    ],
    targets: [
        .executableTarget(
            name: "MacCortex",
            path: "Sources/MacCortex"
        ),
        .testTarget(
            name: "MacCortexTests",
            dependencies: ["MacCortex"],
            path: "Tests/MacCortexTests"
        )
    ]
)
