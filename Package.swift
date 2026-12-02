// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Ancla",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "AnclaCore", targets: ["AnclaCore"]),
    ],
    targets: [
        .target(name: "AnclaCore"),
        .testTarget(name: "AnclaCoreTests", dependencies: ["AnclaCore"]),
    ]
)
