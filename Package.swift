// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CC2Codex",
    defaultLocalization: "zh-Hant",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "cc2codex", targets: ["BridgeCLI"]),
        .executable(name: "CC2CodexApp", targets: ["CC2CodexApp"]),
        .executable(name: "CC2CodexInstaller", targets: ["Installer"]),
    ],
    targets: [
        .target(name: "BridgeCore"),
        .executableTarget(name: "BridgeCLI", dependencies: ["BridgeCore"]),
        .executableTarget(name: "CC2CodexApp", dependencies: ["BridgeCore"]),
        .executableTarget(name: "Installer"),
        .testTarget(name: "BridgeCoreTests", dependencies: ["BridgeCore", "Installer"]),
    ]
)
