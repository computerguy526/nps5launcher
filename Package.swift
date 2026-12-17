// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "nps5launcher",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "LauncherCore", path: "Sources/LauncherCore"),
        .executableTarget(name: "nps5launcher", dependencies: ["LauncherCore"], path: "Sources/NPS5Launcher"),
        .testTarget(name: "LauncherCoreTests", dependencies: ["LauncherCore"], path: "Tests/LauncherCoreTests"),
    ]
)
