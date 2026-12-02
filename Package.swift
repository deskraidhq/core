// swift-tools-version: 6.2
import PackageDescription

// The input core shared between the DeskRaid app (deskraidhq/bossrush) and its helper, plus the
// helper itself. Mirrors the app target's settings so moved types keep their isolation semantics
// verbatim:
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
        .library(name: "DeskRaidHelperCore", targets: ["DeskRaidHelperCore"]),
        // The app bundle's inner executable. `Scripts/build-helper-bundle.sh` wraps it in
        // Dist/DeskRaidHelper.app: the Input Monitoring grant is keyed by the bundle, so the
        // bundle is the thing that ships and this target is only ever built inside one.
        .executable(name: "deskraid-helper", targets: ["deskraid-helper"])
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
        .executableTarget(
            name: "deskraid-helper",
            dependencies: ["DeskRaidInputKit", "DeskRaidHelperCore"],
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
