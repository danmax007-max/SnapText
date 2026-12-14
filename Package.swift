// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "SnapText",
    platforms: [
        .macOS(.v27)
    ],
    products: [
        .library(
            name: "SnapTextCore",
            targets: ["SnapTextCore"]
        ),
        .executable(
            name: "SnapText",
            targets: ["SnapText"]
        )
    ],
    targets: [
        .target(
            name: "SnapTextCore",
            dependencies: []
        ),
        .executableTarget(
            name: "SnapText",
            dependencies: ["SnapTextCore"]
        ),
        .testTarget(
            name: "SnapTextTests",
            dependencies: ["SnapTextCore"]
        )
    ]
)
