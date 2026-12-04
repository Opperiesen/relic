// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RelicCore",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "MinervaKit", targets: ["MinervaKit"]),
    ],
    targets: [
        .target(name: "MinervaKit"),
        .testTarget(name: "MinervaKitTests", dependencies: ["MinervaKit"]),
    ]
)
