// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "LocalScribe",
    platforms: [
        .macOS("14.2")
    ],
    products: [
        .executable(name: "LocalScribe", targets: ["LocalScribe"])
    ],
    targets: [
        .executableTarget(
            name: "LocalScribe",
            path: "Sources/LocalScribe"
        )
    ]
)
