// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RelicCore",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "MinervaKit", targets: ["MinervaKit"]),
        .library(name: "TorrentEngine", targets: ["TorrentEngine"]),
    ],
    targets: [
        .target(name: "MinervaKit"),
        .testTarget(
            name: "MinervaKitTests",
            dependencies: ["MinervaKit"],
            resources: [.copy("Fixtures")]
        ),

        // Built by scripts/build-libtorrent.sh (not committed).
        .binaryTarget(name: "RelicTorrent", path: "Vendor/RelicTorrent.xcframework"),
        .target(
            name: "TorrentEngine",
            dependencies: ["RelicTorrent"],
            linkerSettings: [
                .linkedLibrary("c++"),
                .linkedFramework("CoreFoundation"),
                .linkedFramework("SystemConfiguration"),
                .linkedFramework("Security"),
            ]
        ),
        .testTarget(
            name: "TorrentEngineTests",
            dependencies: ["TorrentEngine"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
