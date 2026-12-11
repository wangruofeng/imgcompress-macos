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
    }
    @Test func deduplicatesConcurrentWork() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let input = try fixture(root, width: 1200, height: 800), core = try engine(root)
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
