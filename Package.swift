// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "teams-fast",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .executable(name: "teams-fast", targets: ["TeamsFast"]),
        .library(name: "TeamsFastCore", targets: ["TeamsFastCore"]),
    ],
    targets: [
        .target(
            name: "TeamsFastCore"
        ),
        .executableTarget(
            name: "TeamsFast",
            dependencies: ["TeamsFastCore"]
        ),
        .testTarget(
            name: "TeamsFastCoreTests",
            dependencies: ["TeamsFastCore"]
        ),
        .testTarget(
            name: "TeamsFastUITests",
            dependencies: ["TeamsFast", "TeamsFastCore"],
            resources: [.copy("Reference")]
        ),
    ]
)
