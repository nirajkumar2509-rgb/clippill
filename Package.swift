// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ClipPill",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "ClipPill",
            path: "Sources/ClipPill",
            linkerSettings: [.linkedFramework("Carbon")]
        ),
        .testTarget(
            name: "ClipPillTests",
            dependencies: ["ClipPill"],
            path: "Tests/ClipPillTests"
        ),
    ]
)
