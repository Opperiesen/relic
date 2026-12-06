// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RelicCore",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "MinervaKit", targets: ["MinervaKit"]),
        .library(name: "TorrentEngine", targets: ["TorrentEngine"]),
        .library(name: "LibraryKit", targets: ["LibraryKit"]),
        .library(name: "DeviceKit", targets: ["DeviceKit"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift", from: "7.0.0"),
        .package(url: "https://github.com/weichsel/ZIPFoundation", from: "0.9.19"),
    ],
    targets: [
        .target(
            name: "MinervaKit",
            dependencies: [.product(name: "GRDB", package: "GRDB.swift")],
            resources: [.process("Resources")]
        ),
        .testTarget(
            name: "MinervaKitTests",
            dependencies: ["MinervaKit"],
            resources: [.copy("Fixtures")]
        ),

        .target(name: "LibraryKit", dependencies: ["MinervaKit", "ZIPFoundation"]),
        .testTarget(name: "LibraryKitTests", dependencies: ["LibraryKit", "ZIPFoundation"]),
        .target(
            name: "DeviceKit",
            dependencies: ["MinervaKit", "ZIPFoundation"],
            resources: [.copy("Profiles")]
        ),
        .testTarget(name: "DeviceKitTests", dependencies: ["DeviceKit", "ZIPFoundation"]),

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
