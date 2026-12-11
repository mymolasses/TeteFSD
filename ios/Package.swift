// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "TeteFSDCore",
    platforms: [
        .iOS(.v16),
        .macOS(.v14),
    ],
    products: [
        .library(name: "TeteFSDCore", targets: ["TeteFSDCore"]),
    ],
    targets: [
        .target(name: "TeteFSDCore", path: "Sources/TeteFSDCore"),
        .testTarget(
            name: "TeteFSDCoreTests",
            dependencies: ["TeteFSDCore"],
            path: "Tests/TeteFSDCoreTests"
        ),
    ]
)
