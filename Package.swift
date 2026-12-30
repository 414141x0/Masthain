// swift-tools-version: 6.4
import PackageDescription

let settings: [SwiftSetting] = [
    .strictMemorySafety(), .enableUpcomingFeature("InternalImportsByDefault"), .enableUpcomingFeature("ExistentialAny"), .enableUpcomingFeature("MemberImportVisibility"),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"), .enableExperimentalFeature("Lifetimes"),
]
let interface: [SwiftSetting] = settings + [.defaultIsolation(MainActor.self)]
func own(_ name: String, _ version: Version) -> Package.Dependency { .package(url: "https://github.com/414141x0/\(name)", from: version) }
func loom(_ names: String...) -> [Target.Dependency] { names.map { .product(name: $0, package: "loom") } }

let package = Package(
    name: "Masthain",
    platforms: [.macOS("27.0"), .iOS("27.0"), .visionOS("27.0")],
    products: [
        .library(name: "MasthainCore", targets: ["MasthainCore"]),
        .library(name: "MasthainUI", targets: ["MasthainUI"]),
        .executable(name: "Masthain", targets: ["Masthain"]),
    ],
    dependencies: [
        own("loom", "0.1.3"),
        own("swift-json", "0.1.1"), own("swift-tls", "0.1.0"), own("swift-parallel", "0.2.0"), own("swift-simd", "0.6.0"),
        own("swift-font", "0.5.1"), own("swift-cg", "0.4.4"), own("swift-symbols", "0.3.0"), own("swift-locale", "0.1.0"),
    ],
    targets: [
        .target(
            name: "MasthainCore",
            dependencies: [
                .product(name: "JSON", package: "swift-json"), .product(name: "TLS", package: "swift-tls"), .product(name: "TLSCore", package: "swift-tls"),
                .product(name: "SIMDKit", package: "swift-simd"), .product(name: "FontGraphics", package: "swift-font"),
            ] + loom("Loom"),
            swiftSettings: settings),
        .target(
            name: "MasthainUI",
            dependencies: ["MasthainCore", .product(name: "Parallel", package: "swift-parallel"), .product(name: "Raster", package: "swift-cg"), .product(name: "LocaleKit", package: "swift-locale"), .product(name: "VectorSymbols", package: "swift-symbols")]
                + loom("Loom", "LoomFlow", "LoomMedia", "LoomSystem", "LoomViews"),
            swiftSettings: interface),
        .executableTarget(
            name: "Masthain",
            dependencies: ["MasthainUI"] + loom("Loom", "LoomApple", "LoomViews"),
            swiftSettings: interface),
        .testTarget(
            name: "MasthainTests",
            dependencies: ["MasthainCore", "MasthainUI", .product(name: "TLS", package: "swift-tls"), .product(name: "TLSCore", package: "swift-tls"), .product(name: "TLSTypes", package: "swift-tls"), .product(name: "JSON", package: "swift-json"), .product(name: "FontLayout", package: "swift-font"), .product(name: "Raster", package: "swift-cg")] + loom("Loom", "LoomViews"),
            swiftSettings: [.enableUpcomingFeature("NonisolatedNonsendingByDefault")]),
    ]
)
