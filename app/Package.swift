// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "RexRoar",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "RexRoarCore"),
        .executableTarget(name: "RexRoar", dependencies: ["RexRoarCore"]),
        .testTarget(name: "RexRoarCoreTests", dependencies: ["RexRoarCore"]),
    ]
)
