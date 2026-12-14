// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "TeamZip",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .executable(name: "TeamZip", targets: ["TeamZip"]),
        .library(name: "TeamZipCore", targets: ["TeamZipCore"]),
    ],
    targets: [
        .target(
            name: "TeamZipCore"
        ),
        .executableTarget(
            name: "TeamZip",
            dependencies: ["TeamZipCore"]
        ),
        .testTarget(
            name: "TeamZipCoreTests",
            dependencies: ["TeamZipCore"]
        ),
    ]
)
