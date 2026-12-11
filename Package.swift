// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AntigravityIsland",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "AntigravityIslandCore", targets: ["AntigravityIslandCore"]),
        .executable(name: "AntigravityIsland", targets: ["AntigravityIsland"]),
        .executable(name: "agy-island-hook", targets: ["AgyIslandHook"])
    ],
    targets: [
        .target(
            name: "AntigravityIslandCore",
            path: "Sources/AntigravityIslandCore"
        ),
        .executableTarget(
            name: "AgyIslandHook",
            dependencies: ["AntigravityIslandCore"],
            path: "Sources/AgyIslandHook"
        ),
        .executableTarget(
            name: "AntigravityIsland",
            dependencies: ["AntigravityIslandCore"],
            path: "Sources/AntigravityIsland"
        ),
        .testTarget(
            name: "AntigravityIslandCoreTests",
            dependencies: ["AntigravityIslandCore"],
            path: "Tests/AntigravityIslandCoreTests"
        )
    ]
)
