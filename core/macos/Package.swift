// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Butler",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "ButlerCore", targets: ["ButlerCore"]),
        .library(name: "ButlerMacHostKit", targets: ["ButlerMacHostKit"]),
        .library(name: "ButlerIntelligenceHost", targets: ["ButlerIntelligenceHost"]),
        .executable(name: "ButlerMacHost", targets: ["ButlerMacHost"]),
        .executable(name: "butler-bridge-host", targets: ["ButlerBridgeHost"])
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.0.0")
    ],
    targets: [
        .target(
            name: "ButlerCore",
            dependencies: [],
            path: "Sources/ButlerCore"
        ),
        .target(
            name: "ButlerMacHostKit",
            dependencies: [
                "ButlerCore",
                "ButlerIntelligenceHost",
                .product(name: "GRDB", package: "GRDB.swift")
            ],
            path: "Sources/ButlerMacHost"
        ),
        .target(
            name: "ButlerIntelligenceHost",
            dependencies: ["ButlerCore"],
            path: "Sources/ButlerIntelligenceHost",
            exclude: ["Supervisor/AGENTS.md"]
        ),
        .executableTarget(
            name: "ButlerMacHost",
            dependencies: [
                "ButlerMacHostKit"
            ],
            path: "Sources/ButlerMacHostEntry"
        ),
        .executableTarget(
            name: "ButlerBridgeHost",
            dependencies: [
                "ButlerCore"
            ],
            path: "Sources/ButlerBridgeHost"
        ),
        .testTarget(
            name: "ButlerCoreTests",
            dependencies: ["ButlerCore"],
            path: "Tests/ButlerCoreTests"
        ),
        .testTarget(
            name: "ButlerIntelligenceHostTests",
            dependencies: ["ButlerCore", "ButlerIntelligenceHost"],
            path: "Tests/ButlerIntelligenceHostTests"
        ),
        .testTarget(
            name: "ButlerMacHostTests",
            dependencies: ["ButlerCore", "ButlerMacHostKit", "ButlerIntelligenceHost"],
            path: "Tests/ButlerMacHostTests"
        )
    ]
)
