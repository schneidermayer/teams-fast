// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "teams-lite",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .executable(name: "teams-lite", targets: ["TeamsLite"]),
        .library(name: "TeamsLiteCore", targets: ["TeamsLiteCore"]),
    ],
    targets: [
        .target(
            name: "TeamsLiteCore"
        ),
        .executableTarget(
            name: "TeamsLite",
            dependencies: ["TeamsLiteCore"]
        ),
        .testTarget(
            name: "TeamsLiteCoreTests",
            dependencies: ["TeamsLiteCore"]
        ),
        .testTarget(
            name: "TeamsLiteUITests",
            dependencies: ["TeamsLite", "TeamsLiteCore"],
            resources: [.copy("Reference")]
        ),
    ]
)
