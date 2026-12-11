// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ImgCompressNative",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "CompressionCore", targets: ["CompressionCore"]),
        .executable(name: "imgcompress", targets: ["CompressionCLI"]),
        .executable(name: "compression-bench", targets: ["CompressionBench"]),
        .executable(name: "ImgCompressNative", targets: ["MacApp"])
    ],
    targets: [
        .systemLibrary(name: "CWebP", pkgConfig: "libwebp", providers: [.brew(["webp"])]),
        .target(name: "ImageCodecs", dependencies: ["CWebP"]),
        .target(name: "CompressionCore", dependencies: ["ImageCodecs"]),
        .executableTarget(name: "MacApp", dependencies: ["CompressionCore", "ImageCodecs"]),
        .target(name: "CLIKit", dependencies: ["CompressionCore", "ImageCodecs"]),
        .executableTarget(name: "CompressionCLI", dependencies: ["CLIKit"]),
        .testTarget(name: "CompressionCLITests", dependencies: ["CLIKit"]),
        .executableTarget(name: "CompressionBench", dependencies: ["CompressionCore", "ImageCodecs"]),
        .testTarget(name: "CompressionCoreTests", dependencies: ["CompressionCore", "ImageCodecs"]),
        .testTarget(name: "MacAppTests", dependencies: ["MacApp", "ImageCodecs"])
    ]
)
