// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Gluon",
    platforms: [.macOS("15.0")],
    products: [
        .executable(name: "Gluon", targets: ["Gluon"]),
        // Command-line front end of the setup steps (the app calls GluonCore directly; scripts/install-steam.sh and
        // scripts/import-gptk.sh are thin shims around this executable). ADR 0022.
        .executable(name: "gluon-setup", targets: ["GluonSetupCLI"]),
    ],
    dependencies: [
        // GluonKit: the config.vdf editor (SteamCompatMap) is shared with the launcher instead of being duplicated.
        .package(path: "../launcher"),
    ],
    targets: [
        // Action layer: no UI code, fully testable.
        .target(name: "GluonCore", dependencies: [.product(name: "GluonKit", package: "launcher")]),
        .executableTarget(name: "Gluon", dependencies: ["GluonCore", .product(name: "GluonKit", package: "launcher")]),
        .executableTarget(name: "GluonSetupCLI", dependencies: ["GluonCore"]),
        .testTarget(name: "GluonCoreTests", dependencies: ["GluonCore"]),
    ]
)
