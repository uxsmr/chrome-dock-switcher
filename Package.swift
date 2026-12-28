// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "ChromeDock",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "ChromeDock", targets: ["ChromeDock"])],
    dependencies: [
        .package(url: "https://github.com/jaywcjlove/PermissionFlow.git", exact: "3.1.0")
    ],
    targets: [
        .executableTarget(
            name: "ChromeDock",
            dependencies: [.product(name: "PermissionFlow", package: "PermissionFlow")],
            path: "Sources",
            exclude: ["Launcher", "LoginItem", "Tools"],
            sources: ["ChromeDock", "Shared"]
        )
    ],
    swiftLanguageModes: [.v5]
)
