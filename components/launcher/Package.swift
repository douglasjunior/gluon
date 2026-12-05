// swift-tools-version:5.9
import PackageDescription

// The launcher (Steam-facing `gluon`) and the offline Steam config.vdf editor `steam-compat-map`.
// No third-party dependencies. GluonKit holds all logic so the app can reuse it; the two executables are thin mains.
// GluonKit layers: Launch (verbs, orchestration), Environment (env decisions), Prefix (prefix setup), Steam (config.vdf,
// registry), Detection (D3D12 heuristics), Support (filesystem, processes, side-effect gateway).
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
