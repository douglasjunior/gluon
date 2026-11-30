// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Gluon",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "Gluon", targets: ["Gluon"])],
    targets: [
        // Action layer: no UI code, fully testable.
        .target(name: "GluonCore"),
        .executableTarget(name: "Gluon", dependencies: ["GluonCore"]),
        .testTarget(name: "GluonCoreTests", dependencies: ["GluonCore"]),
    ]
)
