// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Butler",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "ButlerCore", targets: ["ButlerCore"]),
        .executable(name: "ButlerMacHost", targets: ["ButlerMacHost"]),
        .executable(name: "butler-bridge-host", targets: ["ButlerBridgeHost"])
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.0.0"),
        .package(url: "https://github.com/sindresorhus/KeyboardShortcuts.git", from: "2.0.0")
    ],
    targets: [
        .target(
            name: "ButlerCore",
            dependencies: [],
            path: "Sources/ButlerCore"
        ),
        .executableTarget(
            name: "ButlerMacHost",
            dependencies: [
                "ButlerCore",
                .product(name: "GRDB", package: "GRDB.swift"),
                .product(name: "KeyboardShortcuts", package: "KeyboardShortcuts")
            ],
            path: "Sources/ButlerMacHost"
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
            name: "ButlerMacHostTests",
            dependencies: ["ButlerCore", "ButlerMacHost"],
            path: "Tests/ButlerMacHostTests"
        )
    ]
)
