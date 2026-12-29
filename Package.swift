// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BeamClip",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "BeamClipCore", targets: ["BeamClipCore"]),
        .executable(name: "BeamClip", targets: ["BeamClipApp"])
    ],
    targets: [
        .target(
            name: "BeamClipCore",
            path: "Sources/BeamClipCore"
        ),
        .executableTarget(
            name: "BeamClipApp",
            dependencies: ["BeamClipCore"],
            path: "Sources/BeamClipApp"
        )
    ]
)
