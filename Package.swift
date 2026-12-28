// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ChromeDockSwitcher",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "Shared"),
        .executableTarget(name: "DockSetup", dependencies: ["Shared"]),
        .executableTarget(name: "DockSetupUI", dependencies: ["Shared"]),
        .executableTarget(name: "DockHelper", dependencies: ["Shared"]),
        .executableTarget(name: "DockLauncher", dependencies: ["Shared"]),
    ]
)
