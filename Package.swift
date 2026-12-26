// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Ledge",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "LedgeApp", targets: ["LedgeApp"]),
        .executable(name: "ledge-hook", targets: ["ledge-hook"]),
        .executable(name: "ledge-statusline", targets: ["ledge-statusline"]),
    ],
    dependencies: [
        .package(url: "https://github.com/hummingbird-project/hummingbird.git", from: "2.0.0"),
        // For Ledge's own HTTPS certificate; all three already come with hummingbird.
        .package(url: "https://github.com/apple/swift-certificates.git", from: "1.21.0"),
        .package(url: "https://github.com/apple/swift-crypto.git", from: "5.0.0"),
        .package(url: "https://github.com/apple/swift-asn1.git", from: "1.7.0"),
    ],
    targets: [
        // Libraries
        .target(name: "LedgeProto"),
        .target(name: "LedgeCore", dependencies: ["LedgeProto"]),
        .target(name: "LedgeSystem", dependencies: ["LedgeCore", "LedgeProto"]),
        .target(name: "LedgeClaude", dependencies: ["LedgeCore", "LedgeProto"]),
        .target(name: "LedgeMac", dependencies: ["LedgeCore", "LedgeProto"]),
        .target(name: "LedgeShimCore", dependencies: ["LedgeProto"]),
        .target(
            name: "LedgeServer",
            dependencies: [
                "LedgeCore", "LedgeProto",
                .product(name: "Hummingbird", package: "hummingbird"),
                .product(name: "HummingbirdTLS", package: "hummingbird"),
                .product(name: "X509", package: "swift-certificates"),
                .product(name: "Crypto", package: "swift-crypto"),
                .product(name: "SwiftASN1", package: "swift-asn1"),
            ]
        ),

        // Executables
        .executableTarget(
            name: "LedgeApp",
            dependencies: ["LedgeProto", "LedgeCore", "LedgeSystem", "LedgeClaude", "LedgeMac", "LedgeServer"]
        ),
        .executableTarget(name: "ledge-hook", dependencies: ["LedgeShimCore", "LedgeProto"]),
        .executableTarget(name: "ledge-statusline", dependencies: ["LedgeShimCore", "LedgeProto"]),

        // Tests (Swift Testing), one per library module
        .testTarget(name: "LedgeProtoTests", dependencies: ["LedgeProto"]),
        .testTarget(name: "LedgeCoreTests", dependencies: ["LedgeCore"]),
        .testTarget(name: "LedgeSystemTests", dependencies: ["LedgeSystem"]),
        .testTarget(name: "LedgeClaudeTests", dependencies: ["LedgeClaude"]),
        .testTarget(name: "LedgeMacTests", dependencies: ["LedgeMac"]),
        .testTarget(name: "LedgeShimCoreTests", dependencies: ["LedgeShimCore"]),
        .testTarget(name: "LedgeServerTests", dependencies: ["LedgeServer"]),
        .testTarget(name: "LedgeAppTests", dependencies: ["LedgeApp", "LedgeClaude", "LedgeCore", "LedgeMac", "LedgeProto", "LedgeSystem"]),
    ],
    swiftLanguageModes: [.v5]
)
