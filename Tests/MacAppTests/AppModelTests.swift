import Foundation
import Testing
import ImageCodecs
import ImageIO
import AppKit
@testable import MacApp

@Suite(.serialized) @MainActor struct AppModelTests {
    private func root() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("imgcompress-app-test-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
    private func image(_ url: URL) throws {
        try NativeCodec.encode(Raster(rgba: [UInt8](repeating: 180, count: 32 * 24 * 4), width: 32, height: 24),
                               to: url, options: .init(format: .png))
    }
    private func awaitImport(_ model: AppModel) async throws {
        for _ in 0..<500 {
            if !model.isImporting { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("图片导入超时")
    }
    @Test func importsAndRejectsBadFiles() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("image.png"), bad = root.appendingPathComponent("bad.png")
        try image(file); try Data("invalid".utf8).write(to: bad)
        let model = AppModel(preferences: nil); defer { model.cleanup() }
        model.add([file, file, bad]); try await awaitImport(model)
        #expect(model.items.count == 2 && model.validCount == 1)
        #expect(model.items.last?.state == .failed)
        model.clear(); #expect(model.items.isEmpty)
    }
    @Test func compressesBatchWithUniqueNames() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("second")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let a = root.appendingPathComponent("same.png"), b = folder.appendingPathComponent("same.png")
        try image(a); try image(b)
        let original = try Data(contentsOf: a)
        let model = AppModel(preferences: nil); defer { model.cleanup() }
        model.format = .webp; model.outputFolder = root; model.add([a, b]); try await awaitImport(model)
        #expect(model.concurrentJobs == 2 && model.batchDuration == nil)
        model.concurrentJobs = 4
        model.start(); await model.waitForCompletion()
        #expect(model.batchDuration != nil && model.batchDuration! > .zero)
        #expect(model.batchConcurrentJobs == 4)
        #expect(model.batchTimingText?.contains("本次总耗时") == true)
        #expect(!model.isRunning && model.items.allSatisfy { $0.state == .done })
        let outputs = model.items.compactMap(\.output)
        #expect(Set(outputs.map(\.lastPathComponent)) == Set(["same.webp", "same-2.webp"]))
        for output in outputs { #expect(try NativeCodec.inspect(output).format == .webp) }
        #expect(try Data(contentsOf: a) == original)
        #expect(model.completedOutputBytes > 0 && model.lastBatchFolder != nil)
        model.concurrentJobs = 1
        model.start()
        #expect(model.batchDuration == nil)
        await model.waitForCompletion()
        #expect(model.batchConcurrentJobs == 1 && model.batchDuration! > .zero)
        model.clear()
        #expect(model.batchDuration == nil && model.batchTimingText == nil)
    }
    @Test func persistsConcurrencyAndTimesCancellation() async throws {
        let suite = "imgcompress-tests-" + UUID().uuidString
        let preferences = try #require(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        preferences.set(7, forKey: "concurrentJobs")
        let model = AppModel(preferences: preferences); defer { model.cleanup() }
        #expect(model.concurrentJobs == 2)
        model.concurrentJobs = 8
        let restored = AppModel(preferences: preferences); defer { restored.cleanup() }
        #expect(restored.concurrentJobs == 8)
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("image.png"); try image(file)
        model.outputFolder = root; model.add([file]); try await awaitImport(model)
        model.start(); model.cancel(); await model.waitForCompletion()
        #expect(model.batchDuration != nil && !model.isRunning)
        #expect(model.summary.contains("已停止"))
    }
    @Test func automaticBatchPrefersWebPAndKeepsUniqueStems() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let png = root.appendingPathComponent("same.png"); try image(png)
        let raster = try NativeCodec.decode(png)
        let jpeg = root.appendingPathComponent("same.jpg"), webp = root.appendingPathComponent("same.webp")
        try NativeCodec.encode(raster, to: jpeg, options: .init(format: .jpeg))
        try NativeCodec.encode(raster, to: webp, options: .init(format: .webp))
        let model = AppModel(preferences: nil); defer { model.cleanup() }
        #expect(model.format == .automatic)
        model.lossless = true // 切换到自动后不沿用手动 WebP 无损开关。
        model.outputFolder = root; model.add([png, jpeg, webp]); try await awaitImport(model)
        model.start(); await model.waitForCompletion()
        #expect(model.items.allSatisfy { $0.state == .done })
        #expect(model.items.compactMap(\.resultFormat) == [.webp, .webp, .webp])
        #expect(model.items.compactMap(\.output).map(\.lastPathComponent) == ["same.webp", "same-2.webp", "same-3.webp"])
        #expect(model.items.allSatisfy { ($0.outputBytes ?? Int.max) <= $0.bytes })
    }
    @Test func pastesClipboardImagesAndFileURLs() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let input = root.appendingPathComponent("clipboard.png"); try image(input)
        let model = AppModel(preferences: nil); defer { model.cleanup() }
        let pasteboard = NSPasteboard(name: .init("imgcompress-test-" + UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        let png = try Data(contentsOf: input)
        for type in [NSPasteboard.PasteboardType.png, .tiff] {
            pasteboard.clearContents()
            let data: Data
            if type == .tiff { data = try #require(NSImage(data: png)?.tiffRepresentation) }
            else { data = png }
            #expect(pasteboard.setData(data, forType: type))
            model.paste(from: pasteboard); try await awaitImport(model)
            #expect(model.validCount == 1)
            let item = try #require(model.items.first)
            #expect(item.inputFormat == .png && item.dimensions == "32 × 24")
            #expect(try NativeCodec.decode(item.input).rgba == NativeCodec.decode(input).rgba)
            model.clear()
        }
        let second = root.appendingPathComponent("second.png"); try image(second)
        pasteboard.clearContents()
        #expect(pasteboard.writeObjects([input as NSURL, second as NSURL]))
        model.paste(from: pasteboard); try await awaitImport(model)
        #expect(model.validCount == 2)
        model.paste(from: pasteboard); try await awaitImport(model)
        #expect(model.items.count == 2)
        #expect(try Data(contentsOf: input) == png)
        model.clear(); pasteboard.clearContents()
        pasteboard.setString("not an image", forType: .string)
        model.paste(from: pasteboard)
        #expect(model.items.isEmpty && model.alert == "剪贴板中没有图片或图片文件。")
    }
    @Test func previewAppliesImageOrientation() throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let png = root.appendingPathComponent("base.png"); try image(png)
        let source = try #require(CGImageSourceCreateWithURL(png as CFURL, nil))
        let cg = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let jpeg = root.appendingPathComponent("rotated.jpg")
        let destination = try #require(CGImageDestinationCreateWithURL(jpeg as CFURL, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, cg, [kCGImagePropertyOrientation: 6] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        let preview = try PreviewLoader.load(jpeg)
        #expect(preview.image.width == 24 && preview.image.height == 32)
        #expect(preview.dimensions == "24 × 32")
    }
    @Test func previewLoadsBoundedImagesAndHandlesMissingFiles() throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let input = root.appendingPathComponent("large.png")
        try NativeCodec.encode(Raster(rgba: [UInt8](repeating: 255, count: 3000 * 20 * 4), width: 3000, height: 20),
                               to: input, options: .init(format: .png))
        let pair = ComparisonPair(input: input, output: input, keptOriginal: true)
        let images = try PreviewLoader.load(pair)
        #expect(images.original.info.width == 3000)
        #expect(images.original.image.width <= PreviewLoader.maximumEdge)
        #expect(images.original.image.width == images.output.image.width)
        #expect(throws: (any Error).self) { try PreviewLoader.load(root.appendingPathComponent("missing.png")) }
    }
    @Test func nonWebPDoesNotApplyStaleLosslessSetting() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("image.png"); try image(file)
        let model = AppModel(preferences: nil); defer { model.cleanup() }
        model.outputFolder = root; model.lossless = true; model.format = .jpeg; model.maxWidth = 16
        model.add([file]); try await awaitImport(model)
        model.start(); await model.waitForCompletion()
        let output = try #require(model.items.first?.output)
        #expect(try NativeCodec.inspect(output).width == 16)
    }
}
