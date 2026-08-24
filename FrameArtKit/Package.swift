// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "FrameArtKit",
    platforms: [
        .tvOS("18.0")
    ],
    products: [
        .library(name: "FrameArtKit", targets: ["FrameArtKit"]),
        .library(name: "FrameArtCore", targets: ["FrameArtCore"]),
    ],
    targets: [
        .target(
            name: "FrameArtKit",
            dependencies: ["FrameArtCore"]
        ),
        .target(
            name: "FrameArtCore",
            resources: [
                .process("Resources"),
            ]
        ),
    ]
)
