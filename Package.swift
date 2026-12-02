// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacCortex",
    defaultLocalization: "de",
    platforms: [
        .macOS(.v14)
    ],
    targets: [
        // Zugang zur libarchive von macOS – für verschlüsselte ZIP-Exporte der Mappen.
        .target(
            name: "CArchive",
            path: "Sources/CArchive",
            linkerSettings: [.linkedLibrary("archive")]
        ),
        .executableTarget(
            name: "MacCortex",
            dependencies: ["CArchive"],
            path: "Sources/MacCortex"
        ),
        .testTarget(
            name: "MacCortexTests",
            dependencies: ["MacCortex", "CArchive"],
            path: "Tests/MacCortexTests"
        )
    ]
)
