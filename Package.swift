// swift-tools-version: 6.2
import PackageDescription

// The input core shared between the DeskRaid app (deskraidhq/bossrush) and the
// upcoming helper. Mirrors the app target's settings so moved types keep their
// isolation semantics verbatim:
//   * Swift 5 language mode            (SWIFT_VERSION = 5.0)
//   * default MainActor isolation      (SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor)
//   * macOS 14 deployment target       (MACOSX_DEPLOYMENT_TARGET = 14.0)
let package = Package(
    name: "DeskRaidInputKit",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "DeskRaidInputKit", targets: ["DeskRaidInputKit"]),
        .library(name: "DeskRaidHelperCore", targets: ["DeskRaidHelperCore"])
    ],
    targets: [
        .target(
            name: "DeskRaidInputKit",
            swiftSettings: [
                .swiftLanguageMode(.v5),
                .defaultIsolation(MainActor.self)
            ]
        ),
        .target(
            name: "DeskRaidHelperCore",
            dependencies: ["DeskRaidInputKit"],
            swiftSettings: [
                .swiftLanguageMode(.v5),
                .defaultIsolation(MainActor.self)
            ]
        ),
        .testTarget(
            name: "DeskRaidInputKitTests",
            dependencies: ["DeskRaidInputKit"],
            swiftSettings: [
                .swiftLanguageMode(.v5),
                .defaultIsolation(MainActor.self)
            ]
        ),
        .testTarget(
            name: "DeskRaidHelperCoreTests",
            dependencies: ["DeskRaidHelperCore", "DeskRaidInputKit"],
            swiftSettings: [
                .swiftLanguageMode(.v5),
                .defaultIsolation(MainActor.self)
            ]
        )
    ]
)
