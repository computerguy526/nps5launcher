// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "NPS5Launcher",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "LauncherCore", path: "Sources/LauncherCore"),
        .executableTarget(name: "NPS5Launcher", dependencies: ["LauncherCore"], path: "Sources/NPS5Launcher"),
        .testTarget(name: "LauncherCoreTests", dependencies: ["LauncherCore"], path: "Tests/LauncherCoreTests"),
    ]
)
