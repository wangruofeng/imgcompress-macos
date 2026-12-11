// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ImgCompressNative",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "CompressionCore", targets: ["CompressionCore"]),
        .executable(name: "compression-bench", targets: ["CompressionBench"])
    ],
    targets: [
        .systemLibrary(name: "CWebP", pkgConfig: "libwebp", providers: [.brew(["webp"])]),
        .target(name: "ImageCodecs", dependencies: ["CWebP"]),
        .target(name: "CompressionCore", dependencies: ["ImageCodecs"]),
        .executableTarget(name: "CompressionBench", dependencies: ["CompressionCore", "ImageCodecs"]),
        .testTarget(name: "CompressionCoreTests", dependencies: ["CompressionCore", "ImageCodecs"])
    ]
)
