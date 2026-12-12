// swift-tools-version:5.9
import PackageDescription

// The launcher (Steam-facing `gluon`). No third-party dependencies. GluonKit holds all logic so the app can reuse it
// (the config.vdf editor, the Steam process, the GPTK location); the executable is a thin main.
// GluonKit layers: Launch (verbs, orchestration), Environment (env decisions), Prefix (prefix setup), Steam
// (config.vdf, registry), Detection (D3D12 heuristics, Direct3D generations in an exe), Support (filesystem,
// processes, side-effect gateway).
let package = Package(
    name: "gluon-launcher",
    platforms: [.macOS("15.0")],
    products: [
        .library(name: "GluonKit", targets: ["GluonKit"]),
        .executable(name: "gluon", targets: ["GluonLauncher"]),
    ],
    targets: [
        .target(name: "GluonKit"),
        .executableTarget(name: "GluonLauncher", dependencies: ["GluonKit"]),
        .testTarget(name: "GluonKitTests", dependencies: ["GluonKit"]),
    ]
)
