import Foundation
import Testing
import ImageIO
import CompressionCore
import ImageCodecs
@testable import CompressionCore

private func workspace() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("imgcompress-test-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
}
private func fixture(_ root: URL, width: Int = 96, height: Int = 64, alpha: Bool = false) throws -> URL {
    var pixels = [UInt8](repeating: 255, count: width * height * 4)
    for i in 0..<(width * height) {
        pixels[i * 4] = UInt8(i % 251); pixels[i * 4 + 1] = UInt8((i / width) % 251)
        pixels[i * 4 + 2] = 90; pixels[i * 4 + 3] = alpha ? (i % 2 == 0 ? 0 : 128) : 255
    }
    let file = root.appendingPathComponent(UUID().uuidString + ".png")
    try NativeCodec.encode(.init(rgba: pixels, width: width, height: height), to: file, options: .init(format: .png))
    return file
}
private func engine(_ root: URL, memory: Int = 512 << 20, cache: Int = 512 << 20) throws -> CompressionEngine {
    try CompressionEngine(configuration: .init(workspace: root.appendingPathComponent("engine"), memoryBudget: memory, cacheLimit: cache))
}

@Suite(.serialized) struct CoreTests {
    @Test(arguments: ImageFormat.allCases)
    func convertAndResize(format: ImageFormat) async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let input = try fixture(root), output = root.appendingPathComponent("out." + format.fileExtension)
        let result = try await engine(root).compress(.init(input: input, output: output, options: .init(format: format, maxWidth: 48)))
        #expect(result.width == 48 && result.height == 32)
        #expect(try NativeCodec.inspect(output).format == format)
        #expect(result.outputBytes > 0 && result.route == .encoded)
    }
    @Test func automaticWebPSeparatesSpeedModes() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let input = try fixture(root, alpha: true), compressor = try engine(root)
        for (index, method) in [4, 0, 0].enumerated() {
            let output = root.appendingPathComponent("mode-\(index).auto")
            let result = try await compressor.compress(.init(input: input, output: output,
                options: .init(maxWidth: 48, webpMethod: method), automaticFormat: true))
            #expect(result.route == (index == 2 ? .cacheHit : .encoded))
            #expect(result.width == 48 && result.format == .webp)
        }
    }

    @Test func losslessDecodedPixels() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let input = try fixture(root, alpha: true), output = root.appendingPathComponent("out.webp")
        _ = try await engine(root).compress(.init(input: input, output: output, options: .init(lossless: true)))
        #expect(try NativeCodec.decode(input).rgba == NativeCodec.decode(output).rgba)
    }
    @Test func jpegFlattensTransparency() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let input = try fixture(root, alpha: true), output = root.appendingPathComponent("out.jpg")
        _ = try await engine(root).compress(.init(input: input, output: output, options: .init(format: .jpeg)))
        let pixels = try NativeCodec.decode(output).rgba
        #expect(stride(from: 3, to: pixels.count, by: 4).allSatisfy { pixels[$0] == 255 })
    }
    @Test func noUpscaling() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let input = try fixture(root)
        let result = try await engine(root).compress(.init(input: input, output: root.appendingPathComponent("out.webp"), options: .init(maxWidth: 1920)))
        #expect(result.width == 96 && result.height == 64)
    }
    @Test func persistentCacheAndOptionsKey() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let input = try fixture(root)
        let a = try await engine(root).compress(.init(input: input, output: root.appendingPathComponent("a.webp")))
        let b = try await engine(root).compress(.init(input: input, output: root.appendingPathComponent("b.webp")))
        let c = try await engine(root).compress(.init(input: input, output: root.appendingPathComponent("c.webp"), options: .init(quality: 60)))
        #expect(a.route == .encoded && b.route == .cacheHit && c.route == .encoded)
        #expect(try Data(contentsOf: a.output) == Data(contentsOf: b.output))
    }
    @Test func corruptedCacheRebuilds() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let input = try fixture(root), core = try engine(root)
        _ = try await core.compress(.init(input: input, output: root.appendingPathComponent("a.webp")))
        let cache = root.appendingPathComponent("engine/cache")
        for file in try FileManager.default.contentsOfDirectory(at: cache, includingPropertiesForKeys: nil) where file.pathExtension == "blob" {
            let size = try Data(contentsOf: file).count
            try Data(repeating: 0, count: size).write(to: file)
        }
        let result = try await core.compress(.init(input: input, output: root.appendingPathComponent("b.webp")))
        #expect(result.route == .encoded)
        #expect(try NativeCodec.inspect(result.output).format == .webp)
    }
    @Test func zeroCacheLimitDoesNotStore() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let input = try fixture(root), core = try engine(root, cache: 0)
        for name in ["a", "b"] {
            let result = try await core.compress(.init(input: input, output: root.appendingPathComponent(name + ".webp")))
            #expect(result.route == .encoded)
        }
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("engine/cache").path))
    }
    @Test func deduplicatesConcurrentWork() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let input = try fixture(root, width: 1200, height: 800), core = try engine(root, cache: 0)
        let routes = try await withThrowingTaskGroup(of: ProcessingRoute.self) { group in
            for i in 0..<8 {
                group.addTask {
                    try await core.compress(.init(input: input, output: root.appendingPathComponent("\(i).webp"))).route
                }
            }
            var routes: [ProcessingRoute] = []
            for try await route in group { routes.append(route) }
            return routes
        }
        #expect(routes.filter { $0 == .encoded }.count == 1)
        #expect(routes.contains(.coalesced))
    }
    @Test func refusesOverwriteAndPreservesSource() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let input = try fixture(root), before = try Data(contentsOf: input)
        await #expect(throws: (any Error).self) { try await engine(root).compress(.init(input: input, output: input)) }
        #expect(try Data(contentsOf: input) == before)
    }
    @Test func rejectsMemoryBudgetAndCleansTemporaryFiles() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let input = try fixture(root, width: 1200, height: 800)
        await #expect(throws: (any Error).self) {
            try await engine(root, memory: 16 << 20).compress(.init(input: input, output: root.appendingPathComponent("out.webp")))
        }
        let files = try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("engine"), includingPropertiesForKeys: nil)
        #expect(files.allSatisfy { $0.lastPathComponent == "cache" })
    }
    @Test func cancelledTaskDoesNotExport() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let input = try fixture(root), output = root.appendingPathComponent("out.webp"), core = try engine(root)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await core.compress(.init(input: input, output: output))
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(!FileManager.default.fileExists(atPath: output.path))
    }
    @Test func rejectsBrokenInputAndInvalidOptions() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let broken = root.appendingPathComponent("bad.png")
        try Data("invalid".utf8).write(to: broken)
        #expect(throws: (any Error).self) { try NativeCodec.inspect(broken) }
        #expect(throws: (any Error).self) { try EncodeOptions(quality: 101).validate() }
        #expect(throws: (any Error).self) { try EncodeOptions(maxWidth: 10, lossless: true).validate() }
    }
    @Test func batchIsolatesFailureAndPreservesOrder() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let input = try fixture(root), core = try engine(root)
        let results = try await core.compressBatch([
            .init(input: root.appendingPathComponent("missing.png"), output: root.appendingPathComponent("bad.webp")),
            .init(input: input, output: root.appendingPathComponent("good.webp"))
        ])
        #expect(results.map(\.index) == [0, 1])
        guard case .failure = results[0], case .success = results[1] else {
            Issue.record("单文件失败没有被正确隔离"); return
        }
    }
    @Test(arguments: ImageFormat.allCases)
    func automaticFormatUsesContentAndKeepsSizeBound(format: ImageFormat) async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let png = try fixture(root, alpha: format != .jpeg)
        let source = root.appendingPathComponent("misleading.jpg")
        try NativeCodec.encode(NativeCodec.decode(png), to: source, options: .init(format: format))
        let core = try engine(root)
        for index in 0..<2 {
            let result = try await core.compress(.init(input: source, output: root.appendingPathComponent("out\(index).auto"), automaticFormat: true))
            #expect(result.format == (result.keptOriginal ? format : .webp))
            #expect(result.output.pathExtension == result.format.fileExtension)
            #expect(try NativeCodec.inspect(result.output).format == result.format)
            #expect(result.outputBytes <= result.inputBytes)
            if index == 1 { #expect(result.route == .cacheHit) }
            let original = try NativeCodec.decode(source), output = try NativeCodec.decode(result.output)
            #expect(stride(from: 3, to: original.rgba.count, by: 4).allSatisfy { original.rgba[$0] == output.rgba[$0] })
            if result.keptOriginal { #expect(try Data(contentsOf: result.output) == Data(contentsOf: source)) }
        }
    }
    @Test(arguments: ImageFormat.allCases)
    func automaticSourcePreservesDetectedFormatAndOnlyResizesJPEGAndWebP(format: ImageFormat) async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let png = try fixture(root, alpha: format != .jpeg)
        let source = root.appendingPathComponent("misleading.jpg")
        try NativeCodec.encode(NativeCodec.decode(png), to: source, options: .init(format: format))
        let result = try await engine(root).compress(.init(
            input: source, output: root.appendingPathComponent("result.auto"),
            options: .init(maxWidth: 32), automaticFormatPreference: .source
        ))
        let sourceWidth = try NativeCodec.inspect(source).width
        #expect(result.width == (format == .png ? sourceWidth : 32))
        #expect(result.format == format)
        #expect(result.output.pathExtension == format.fileExtension)
        #expect(try NativeCodec.inspect(result.output).format == format)
    }

    @Test func automaticWebPPreservesTransparentAlpha() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        // 带颜色纹理与透明梯度，确保覆盖实际 WebP 转换，而非更小 PNG 的正常回退。
        var bytes = [UInt8](repeating: 0, count: 128 * 64 * 4)
        var seed: UInt32 = 42
        for pixel in 0..<(128 * 64) {
            for channel in 0..<3 {
                seed = seed &* 1664525 &+ 1013904223
                bytes[pixel * 4 + channel] = UInt8(truncatingIfNeeded: seed >> 24)
            }
            bytes[pixel * 4 + 3] = UInt8((pixel % 128) * 2)
        }
        let input = root.appendingPathComponent("alpha.png")
        try NativeCodec.encode(.init(rgba: bytes, width: 128, height: 64), to: input, options: .init(format: .png))
        let result = try await engine(root).compress(.init(input: input, output: root.appendingPathComponent("transparent.auto"), automaticFormat: true))
        #expect(result.format == .webp && !result.keptOriginal)
        #expect(result.outputBytes < result.inputBytes)
        let before = try NativeCodec.decode(input), after = try NativeCodec.decode(result.output)
        #expect(stride(from: 3, to: before.rgba.count, by: 4).allSatisfy { before.rgba[$0] == after.rgba[$0] })
    }
    @Test func automaticKeepsOriginalWhenWebPSizeIsEqual() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let input = root.appendingPathComponent("white.webp")
        try NativeCodec.encode(.init(rgba: [255, 255, 255, 255], width: 1, height: 1), to: input, options: .init(format: .webp))
        let core = try engine(root)
        let fixed = try await core.compress(.init(input: input, output: root.appendingPathComponent("fixed.webp")))
        #expect(fixed.outputBytes == fixed.inputBytes)
        let automatic = try await core.compress(.init(input: input, output: root.appendingPathComponent("auto.auto"), automaticFormat: true))
        #expect(automatic.keptOriginal && automatic.format == .webp && automatic.route == .encoded)
        #expect(try Data(contentsOf: automatic.output) == Data(contentsOf: input))
    }
    @Test func automaticResizeIsNotReplacedByOriginal() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let input = try fixture(root)
        let result = try await engine(root).compress(.init(input: input, output: root.appendingPathComponent("resized.auto"),
                                                          options: .init(maxWidth: 32), automaticFormat: true))
        #expect(result.width == 32 && !result.keptOriginal)
        #expect(try NativeCodec.inspect(result.output).width == 32)
    }
    @Test func automaticRetainsOriginalAndStillRefusesOverwrite() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let input = root.appendingPathComponent("tiny.png")
        // 1×1 半透明 PNG，仅 70 字节；WebP 容器与透明数据反而更大。
        try Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGOo1nVuAAADfgFs8Y3y6wAAAABJRU5ErkJggg==")!.write(to: input)
        let original = try Data(contentsOf: input)
        let core = try engine(root)
        let result = try await core.compress(.init(input: input, output: root.appendingPathComponent("copy.auto"), automaticFormat: true))
        #expect(result.keptOriginal && result.format == .png && result.output.pathExtension == "png")
        #expect(try Data(contentsOf: result.output) == original)
        let cached = try await core.compress(.init(input: input, output: root.appendingPathComponent("cached.auto"), automaticFormat: true))
        #expect(cached.route == .cacheHit && cached.keptOriginal && cached.format == .png)
        #expect(try Data(contentsOf: cached.output) == original)
        await #expect(throws: (any Error).self) {
            try await core.compress(.init(input: input, output: root.appendingPathComponent("tiny.auto"), automaticFormat: true))
        }
        #expect(try Data(contentsOf: input) == original)
        let fixed = try await core.compress(.init(input: input, output: root.appendingPathComponent("fixed.png"), options: .init(format: .png)))
        #expect(!fixed.keptOriginal && fixed.route == .encoded)
        let optimized = try await core.compress(.init(input: input, output: root.appendingPathComponent("optimized.auto"), automaticFormatPreference: .source))
        #expect(optimized.keptOriginal)
        #expect(try Data(contentsOf: optimized.output) == original)
    }

    @Test func optimizesPNGAtQuality80WithoutChangingDimensionsOrAlpha() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let input = root.appendingPathComponent("photo.png")
        var pixels = [UInt8]()
        var seed: UInt32 = 42
        for index in 0..<(256 * 256) {
            for _ in 0..<3 {
                seed = seed &* 1664525 &+ 1013904223
                pixels.append(UInt8(truncatingIfNeeded: seed >> 24))
            }
            pixels.append(index.isMultiple(of: 8) ? 128 : 255)
        }
        try NativeCodec.encode(.init(rgba: pixels, width: 256, height: 256), to: input, options: .init(format: .png))
        let result = try await engine(root).compress(.init(
            input: input, output: root.appendingPathComponent("optimized.auto"),
            options: .init(quality: 80, maxWidth: 32), automaticFormatPreference: .source
        ))
        #expect(result.format == .png && result.output.pathExtension == "png")
        #expect(result.width == 256 && result.height == 256)
        #expect(!result.keptOriginal && result.outputBytes < result.inputBytes)
        let original = try NativeCodec.decode(input)
        let output = try NativeCodec.decode(result.output)
        #expect(output.rgba != original.rgba)
        #expect(stride(from: 3, to: pixels.count, by: 4).allSatisfy { original.rgba[$0] == output.rgba[$0] })
    }
    @Test func parallelWebPPreservesAlpha() throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let input = try fixture(root, width: 512, height: 512, alpha: true)
        let raster = try NativeCodec.decode(input)
        for method in [0, 4] {
            let file = root.appendingPathComponent("alpha-\(method).webp")
            try NativeCodec.encode(raster, to: file, options: .init(webpMethod: method))
            let decoded = try NativeCodec.decode(file)
            try #require(decoded.rgba.count == raster.rgba.count)
            #expect(stride(from: 3, to: raster.rgba.count, by: 4).allSatisfy { raster.rgba[$0] == decoded.rgba[$0] })
        }
    }

    @Test func cancellingHeadAdmitsNextJobWithoutRelease() async throws {
        let gate = ResourceGate(maxJobs: 2, budget: 100)
        try await gate.acquire(80)
        let first = Task { try await gate.acquire(50) }
        for _ in 0..<100 {
            if await gate.queue.count == 1 { break }
            try await Task.sleep(for: .milliseconds(2))
        }
        let second = Task { try await gate.acquire(20) }
        for _ in 0..<100 {
            if await gate.queue.count == 2 { break }
            try await Task.sleep(for: .milliseconds(2))
        }
        #expect(await gate.queue.count == 2)
        first.cancel()
        await #expect(throws: CancellationError.self) { try await first.value }
        #expect(await gate.bytes == 100)
        await gate.release(80)
        try await second.value
        await gate.release(20)
        #expect(await gate.bytes == 0)
    }

    @Test func adjustsConcurrencyWithoutDroppingMemoryLimit() async throws {
        let gate = ResourceGate(maxJobs: 1, budget: 100)
        try await gate.acquire(40)
        let waiting = Task { try await gate.acquire(40) }
        for _ in 0..<100 {
            if await gate.queue.count == 1 { break }
            try await Task.sleep(for: .milliseconds(2))
        }
        #expect(await gate.active == 1)
        #expect(await gate.queue.count == 1)
        await gate.setMaxJobs(2)
        try await waiting.value
        #expect(await gate.active == 2)
        let memoryWait = Task { try await gate.acquire(40) }
        await gate.setMaxJobs(4)
        for _ in 0..<100 {
            if await gate.queue.count == 1 { break }
            try await Task.sleep(for: .milliseconds(2))
        }
        #expect(await gate.active == 2)
        #expect(await gate.queue.count == 1)
        await gate.setMaxJobs(1)
        await gate.release(40)
        #expect(await gate.active == 1)
        await gate.release(40)
        try await memoryWait.value
        #expect(await gate.active == 1)
        await gate.release(40)
        #expect(await gate.peakActive == 2)
        await gate.resetPeak()
        #expect(await gate.peakActive == 0)
    }
    @Test func rejectsInvalidConcurrencyChanges() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let core = try engine(root)
        for value in [0, -1, 33] {
            await #expect(throws: CompressionError.self) { try await core.setMaxConcurrentJobs(value) }
        }
        try await core.setMaxConcurrentJobs(32)
        try await core.setMaxConcurrentJobs(1)
    }
    @Test func gateCancellationDoesNotLeakReservation() async throws {
        let gate = ResourceGate(maxJobs: 1, budget: 100)
        try await gate.acquire(80)
        let waiting = Task { try await gate.acquire(80) }
        try await Task.sleep(for: .milliseconds(20))
        waiting.cancel()
        await #expect(throws: CancellationError.self) { try await waiting.value }
        await gate.release(80)
        try await gate.acquire(100)
        #expect(await gate.bytes == 100)
        await gate.release(100)
        #expect(await gate.active == 0)
    }
    @Test func cacheEvictionHonorsByteLimit() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let input = try fixture(root), core = try engine(root, cache: 1000)
        for quality in [20, 40, 80, 100] {
            _ = try await core.compress(.init(input: input, output: root.appendingPathComponent("\(quality).webp"), options: .init(quality: quality)))
        }
        let blobs = try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("engine/cache"), includingPropertiesForKeys: [.fileSizeKey]).filter { $0.pathExtension == "blob" }
        let bytes = try blobs.reduce(0) { try $0 + $1.resourceValues(forKeys: [.fileSizeKey]).fileSize! }
        #expect(bytes <= 1000)
    }
    @Test func rejectsAnimation() throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let input = try fixture(root)
        let source = try #require(CGImageSourceCreateWithURL(input as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let gif = root.appendingPathComponent("animated.gif")
        let destination = try #require(CGImageDestinationCreateWithURL(gif as CFURL, "com.compuserve.gif" as CFString, 2, nil))
        CGImageDestinationAddImage(destination, image, nil); CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        #expect(throws: (any Error).self) { try NativeCodec.inspect(gif) }
    }
    @Test func appliesExifOrientation() throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let input = try fixture(root)
        let source = try #require(CGImageSourceCreateWithURL(input as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let jpeg = root.appendingPathComponent("rotated.jpg")
        let destination = try #require(CGImageDestinationCreateWithURL(jpeg as CFURL, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: 6] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        let raster = try NativeCodec.decode(jpeg, maxWidth: 32)
        #expect(raster.width == 32 && raster.height == 48)
    }
}
