// swift-tools-version: 6.0
import PackageDescription

// Throwaway spike S5 package. Never imported by the products.
let package = Package(
    name: "S5",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(url: "https://github.com/hummingbird-project/hummingbird.git", exact: "2.29.0"),
        .package(url: "https://github.com/swift-server/swift-service-lifecycle.git", from: "2.6.0"),
    ],
    targets: [
        .executableTarget(
            name: "s5-server",
            dependencies: [
                .product(name: "Hummingbird", package: "hummingbird"),
                .product(name: "ServiceLifecycle", package: "swift-service-lifecycle"),
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(name: "ShimCore", swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "s5-shim", dependencies: ["ShimCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "s5-shim-foundation", dependencies: ["ShimCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "s5-trivial", swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "s5-trivial-foundation", swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
