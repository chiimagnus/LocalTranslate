// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "LocalTranslate",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "local-translate", targets: ["LocalTranslate"])
    ],
    dependencies: [
        .package(url: "https://github.com/ml-explore/mlx-swift-lm", exact: "3.33.0", traits: []),
        .package(url: "https://github.com/ml-explore/mlx-swift", exact: "0.33.0"),
        .package(url: "https://github.com/huggingface/swift-transformers", exact: "1.4.0")
    ],
    targets: [
        .target(name: "TranslationCore"),
        .target(
            name: "TranslationEngine",
            dependencies: [
                "TranslationCore",
                .product(name: "MLX", package: "mlx-swift"),
                .product(name: "MLXLLM", package: "mlx-swift-lm"),
                .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
                .product(name: "Tokenizers", package: "swift-transformers")
            ]
        ),
        .executableTarget(name: "LocalTranslate", dependencies: ["TranslationCore", "TranslationEngine"]),
        .testTarget(name: "TranslationCoreTests", dependencies: ["TranslationCore"]),
        .testTarget(name: "TranslationEngineTests", dependencies: ["TranslationCore", "TranslationEngine"]),
        .testTarget(name: "LocalTranslateTests", dependencies: ["LocalTranslate", "TranslationCore"])
    ]
)
