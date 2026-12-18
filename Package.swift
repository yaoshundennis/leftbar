// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "LeftBar",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "LeftBar", targets: ["LeftBar"]),
    ],
    targets: [
        .executableTarget(
            name: "LeftBar",
            path: "Sources/LeftBar"
        ),
    ]
)
