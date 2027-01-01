// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BeamClip",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "BeamClipCore", targets: ["BeamClipCore"]),
        .library(name: "BeamClipUI", targets: ["BeamClipUI"]),
        .executable(name: "BeamClip", targets: ["BeamClipApp"])
    ],
    targets: [
        .target(
            name: "BeamClipCore",
            path: "Sources/BeamClipCore"
        ),
        .target(
            name: "BeamClipUI",
            dependencies: ["BeamClipCore"],
            path: "Sources/BeamClipUI"
        ),
        .executableTarget(
            name: "BeamClipApp",
            dependencies: ["BeamClipCore", "BeamClipUI"],
            path: "Sources/BeamClipApp"
        ),
        .testTarget(
            name: "BeamClipCoreTests",
            dependencies: ["BeamClipCore"],
            path: "Tests/BeamClipCoreTests"
        )
    ]
)
