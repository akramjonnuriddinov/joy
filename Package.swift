// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Joy",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "JoyCore"),
        .executableTarget(name: "Joy", dependencies: ["JoyCore"]),
        .testTarget(name: "JoyCoreTests", dependencies: ["JoyCore"]),
    ]
)
