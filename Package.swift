// swift-tools-version: 6.2
// Masthain — High-Performance Embedded Swift Mastodon Client
// Built exclusively on our modular pure Embedded Swift library suite.

import Foundation
import PackageDescription

let useLocalDeps = ProcessInfo.processInfo.environment["USE_LOCAL_DEPS"] != nil

let embeddedSettings: [SwiftSetting] = [
    .enableExperimentalFeature("Lifetimes"),
    .enableExperimentalFeature("SafeInteropWrappers"),
    .strictMemorySafety(),
    .enableUpcomingFeature("InternalImportsByDefault"),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
]

let package = Package(
    name: "Masthain",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [
        .library(name: "MasthainCore", targets: ["MasthainCore"]),
        .library(name: "MasthainUI", targets: ["MasthainUI"]),
        .executable(name: "MasthainApp", targets: ["MasthainApp"]),
        .executable(name: "MasthainEmbeddedMain", targets: ["MasthainEmbeddedMain"]),
    ],
    dependencies: useLocalDeps ? [
        .package(path: "../loom"),
        .package(path: "../swift-simd"),
        .package(path: "../swift-curves"),
        .package(path: "../swift-color"),
        .package(path: "../swift-symbols"),
        .package(path: "../swift-locale"),
        .package(path: "../swift-font"),
        .package(path: "../swift-cg"),
        .package(path: "../swift-ca"),
        .package(path: "../swift-gpu"),
        .package(path: "../swift-media"),
        .package(path: "../swift-parallel"),
        .package(path: "../swift-executors"),
        .package(path: "../swift-cryptography"),
        .package(path: "../swift-tls"),
    ] : [
        .package(url: "https://github.com/414141x0/loom.git", branch: "main"),
        .package(url: "https://github.com/414141x0/swift-simd.git", branch: "main"),
        .package(url: "https://github.com/414141x0/swift-curves.git", branch: "main"),
        .package(url: "https://github.com/414141x0/swift-color.git", branch: "main"),
        .package(url: "https://github.com/414141x0/swift-symbols.git", branch: "main"),
        .package(url: "https://github.com/414141x0/swift-locale.git", branch: "main"),
        .package(url: "https://github.com/414141x0/swift-font.git", branch: "main"),
        .package(url: "https://github.com/414141x0/swift-cg.git", branch: "main"),
        .package(url: "https://github.com/414141x0/swift-ca.git", branch: "main"),
        .package(url: "https://github.com/414141x0/swift-gpu.git", branch: "main"),
        .package(url: "https://github.com/414141x0/swift-media.git", branch: "main"),
        .package(url: "https://github.com/414141x0/swift-parallel.git", branch: "main"),
        .package(url: "https://github.com/414141x0/swift-executors.git", branch: "main"),
        .package(url: "https://github.com/414141x0/swift-cryptography.git", branch: "main"),
        .package(url: "https://github.com/414141x0/swift-tls.git", branch: "main"),
    ],
    targets: [
        .target(
            name: "MasthainCore",
            dependencies: [
                .product(name: "CryptoCore", package: "swift-cryptography"),
                .product(name: "CryptoX509", package: "swift-cryptography"),
                .product(name: "TLSCore", package: "swift-tls"),
                .product(name: "TLS", package: "swift-tls"),
                .product(name: "Parallel", package: "swift-parallel"),
                .product(name: "SIMDKit", package: "swift-simd"),
                .product(name: "FontGraphics", package: "swift-font"),
                .product(name: "ImageCodecs", package: "swift-cg"),
                .product(name: "Raster", package: "swift-cg"),
                .product(name: "Loom", package: "loom"),
                .product(name: "LoomSystem", package: "loom"),
            ],
            swiftSettings: embeddedSettings
        ),
        .target(
            name: "MasthainUI",
            dependencies: [
                "MasthainCore",
                .product(name: "Loom", package: "loom"),
                .product(name: "LoomFlow", package: "loom"),
                .product(name: "LoomMedia", package: "loom"),
                .product(name: "LoomSystem", package: "loom"),
                .product(name: "LoomViews", package: "loom"),
                .product(name: "VectorSymbols", package: "swift-symbols"),
            ],
            swiftSettings: embeddedSettings + [.defaultIsolation(MainActor.self)]
        ),
        .executableTarget(
            name: "MasthainApp",
            dependencies: [
                "MasthainUI",
                .product(name: "Executors", package: "swift-executors"),
                .product(name: "Loom", package: "loom"),
                .product(name: "LoomApple", package: "loom"),
                .product(name: "LoomViews", package: "loom"),
            ],
            swiftSettings: embeddedSettings + [.defaultIsolation(MainActor.self)]
        ),
        .executableTarget(
            name: "MasthainEmbeddedMain",
            dependencies: [
                "MasthainCore",
                "MasthainUI",
                .product(name: "Executors", package: "swift-executors"),
                .product(name: "FontLayout", package: "swift-font"),
                .product(name: "Loom", package: "loom"),
                .product(name: "LoomAgents", package: "loom"),
                .product(name: "LoomFlow", package: "loom"),
                .product(name: "LoomFoundation", package: "loom"),
                .product(name: "LoomSystem", package: "loom"),
                .product(name: "LoomViews", package: "loom"),
            ],
            swiftSettings: embeddedSettings + [.defaultIsolation(MainActor.self)]
        ),
    ]
)
