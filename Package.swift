// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "Dictator",
    platforms: [
        .macOS(.v14)
    ],
    dependencies: [
        .package(url: "https://github.com/soffes/HotKey", from: "0.2.1"),
        .package(url: "https://github.com/ml-explore/mlx-swift", from: "0.33.0")
    ],
    targets: [
        .executableTarget(
            name: "Dictator",
            dependencies: [
                "HotKey",
                .product(name: "MLX", package: "mlx-swift"),
                .product(name: "MLXNN", package: "mlx-swift"),
                .product(name: "MLXFFT", package: "mlx-swift")
            ],
            path: "Sources",
            exclude: ["VersionInfo.swift.template"],
            resources: [
                .process("Assets.xcassets"),
                .copy("Resources")
            ]
        ),
        .testTarget(
            name: "DictatorTests",
            dependencies: ["Dictator"],
            path: "Tests",
            exclude: ["README.md", "__Snapshots__"]
        )
    ]
)
