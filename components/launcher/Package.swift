// swift-tools-version:5.9
import PackageDescription

// Native replacement for launcher/gluon (Python) and scripts/steam-compat-map.py. No third-party dependencies.
// GluonKit holds all logic (EnvBuilder, Quirks, D3D12Detector, PrefixSetup, ProfileLayout, SteamRegistry, Launcher,
// SteamCompatMap) so the app can reuse it; the two executables are thin mains.
let package = Package(
    name: "gluon-launcher",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "GluonKit", targets: ["GluonKit"]),
        .executable(name: "gluon", targets: ["GluonLauncher"]),
        .executable(name: "steam-compat-map", targets: ["SteamCompatMapTool"]),
    ],
    targets: [
        .target(name: "GluonKit"),
        .executableTarget(name: "GluonLauncher", dependencies: ["GluonKit"]),
        .executableTarget(name: "SteamCompatMapTool", dependencies: ["GluonKit"]),
        .testTarget(name: "GluonKitTests", dependencies: ["GluonKit"]),
    ]
)
