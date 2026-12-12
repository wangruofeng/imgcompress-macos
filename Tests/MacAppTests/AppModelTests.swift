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
    private func image(_ url: URL, value: UInt8 = 180) throws {
        try NativeCodec.encode(Raster(rgba: [UInt8](repeating: value, count: 32 * 24 * 4), width: 32, height: 24),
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
    @Test func importsAndCompressesUpTo500Images() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let files = (1...501).map { root.appendingPathComponent("image-\($0).png") }
        try image(files[0])
        for file in files.dropFirst() {
            try FileManager.default.linkItem(at: files[0], to: file)
        }

        let model = AppModel(preferences: nil); defer { model.cleanup() }
        model.add([files[0]])
        try await awaitImport(model)
        model.add(files)
        try await awaitImport(model)
        #expect(model.items.map(\.input) == Array(files.prefix(500)))
        #expect(model.alert == "单批最多添加 500 张图片，其余图片未添加。")

        model.start()
        await model.waitForCompletion()
        #expect(model.items.filter { $0.state == .done }.count == 500)
        #expect(model.batchConcurrentJobs == model.effectiveConcurrentJobs)
        #expect(model.outputFolder == nil && model.lastBatchFolder == nil && model.canExport)
    }

    @Test func compressesBatchWithUniqueNames() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("second")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let a = root.appendingPathComponent("same.png"), b = folder.appendingPathComponent("same.png")
        try image(a); try image(b, value: 120)
        let original = try Data(contentsOf: a)
        let model = AppModel(preferences: nil); defer { model.cleanup() }
        model.format = .webp; model.outputFolder = root; model.add([a, b]); try await awaitImport(model)
        #expect(model.concurrentJobs == AppModel.automaticConcurrency && model.batchDuration == nil)
        model.concurrentJobs = 4
        model.start(); await model.waitForCompletion()
        #expect(model.batchDuration != nil && model.batchDuration! > .zero)
        #expect(model.batchConcurrentJobs == 4)
        #expect(model.batchTimingText?.hasPrefix("总耗时 ") == true)
        #expect(model.batchTimingText?.contains("平均每张") == true)
        #expect(!model.isRunning && model.items.allSatisfy { $0.state == .done })
        let stagedOutputs = model.items.compactMap(\.output)
        #expect(Set(stagedOutputs.map(\.lastPathComponent)) == Set(["same.webp", "same-2.webp"]))
        for output in stagedOutputs { #expect(try NativeCodec.inspect(output).format == .webp) }
        #expect(try Data(contentsOf: a) == original)
        #expect(model.completedOutputBytes > 0 && model.lastBatchFolder == nil && model.canExport)
        #expect(try Set(FileManager.default.contentsOfDirectory(atPath: root.path)) == ["same.png", "second"])

        model.outputFolder = root.appendingPathComponent("missing-folder")
        await model.exportResults()
        #expect(model.alert?.hasPrefix("无法导出结果") == true)
        #expect(model.lastBatchFolder == nil)
        #expect(model.canExport && model.items.compactMap(\.output) == stagedOutputs)
        model.alert = nil
        model.outputFolder = root
        await model.exportResults()
        let exportedFolder = try #require(model.lastBatchFolder)
        #expect(model.summary == "已导出 2 张图片")
        let outputs = model.items.compactMap(\.output)
        #expect(outputs == stagedOutputs.map { exportedFolder.appendingPathComponent($0.lastPathComponent) })
        for (staged, output) in zip(stagedOutputs, outputs) {
            #expect(try Data(contentsOf: staged) == Data(contentsOf: output))
        }
        #expect(!model.canExport)

        model.autoExport = true
        model.concurrentJobs = 1
        model.start()
        #expect(model.batchDuration == nil)
        await model.waitForCompletion()
        #expect(model.batchConcurrentJobs == 1 && model.batchDuration! > .zero)
        #expect(model.lastBatchFolder != nil && model.lastBatchFolder != exportedFolder)
        #expect(model.summary == "已导出 2 张图片")
        model.autoExport = false
        model.concurrentJobs = 8
        model.start(); await model.waitForCompletion()
        #expect(model.items.allSatisfy { $0.state == .done })
        #expect(model.items.map(\.input) == [a, b])

        model.start(); await model.waitForCompletion()
        let timing = model.batchTimingText
        model.remove([try #require(model.items.first).id])
        #expect(model.batchTimingText == timing)
        model.clear()
        #expect(model.batchDuration == nil && model.batchTimingText == nil)
        #expect(outputs.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
    }
    @Test func compressesAndExportsOnlyOutstandingImages() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let first = root.appendingPathComponent("first.png")
        let second = root.appendingPathComponent("second.png")
        let third = root.appendingPathComponent("third.png")
        try image(first); try image(second); try image(third)
        let model = AppModel(preferences: nil); defer { model.cleanup() }
        model.format = .webp
        model.outputFolder = root
        model.add([first]); try await awaitImport(model)
        model.start(); await model.waitForCompletion()
        let staged = try #require(model.items.first?.output)

        model.format = .jpeg
        model.add([second]); try await awaitImport(model)
        model.start(); await model.waitForCompletion()
        #expect(model.batchCount == 1 && model.doneCount == 1)
        #expect(model.batchTimingText?.contains("平均每张") == false)
        #expect(model.items.first?.output == staged)
        #expect(model.items.last?.resultFormat == .jpeg)
        await model.exportResults()
        let firstExport = try #require(model.items.first?.output)
        let secondExport = try #require(model.items.last?.output)
        #expect(firstExport.deletingLastPathComponent() == secondExport.deletingLastPathComponent())
        #expect(!model.canExport)

        model.autoExport = true
        model.add([third]); try await awaitImport(model)
        #expect(model.lastBatchFolder == nil)
        model.start(); await model.waitForCompletion()
        let newFolder = try #require(model.lastBatchFolder)
        #expect(model.summary == "已导出 1 张图片")
        #expect(model.items[0].output == firstExport && model.items[1].output == secondExport)
        #expect(try FileManager.default.contentsOfDirectory(atPath: newFolder.path) == ["third.jpg"])
        #expect(!model.canExport)
    }

    @Test func selectionCompressesAndAutoExportsOnlyRequestedImages() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let inputs = ["first.png", "second.png", "third.png"].map { root.appendingPathComponent($0) }
        for input in inputs { try image(input) }
        let model = AppModel(preferences: nil); defer { model.cleanup() }
        model.add(inputs); try await awaitImport(model)
        let ids = model.items.map(\.id)
        model.start(only: [])
        #expect(!model.isRunning && model.batchCount == 0)
        model.format = .webp
        model.start(only: [ids[1]]); await model.waitForCompletion()
        #expect(model.batchCount == 1 && model.pendingCount == 2)
        let untouched = try #require(model.items[1].output)
        model.start(only: [ids[0]]); await model.waitForCompletion()
        #expect(model.items[2].output == nil)
        model.format = .jpeg
        model.outputFolder = root
        model.autoExport = true
        model.start(only: [ids[0], ids[2]]); await model.waitForCompletion()
        #expect(model.batchCount == 2 && model.doneCount == 2)
        #expect(model.items[1].output == untouched && model.canExport)
        #expect(try NativeCodec.inspect(untouched).format == .webp)
        let folder = try #require(model.lastBatchFolder)
        #expect(try Set(FileManager.default.contentsOfDirectory(atPath: folder.path)) == ["first.jpg", "third.jpg"])
        await model.exportResults()
        #expect(model.summary == "已导出 1 张图片" && !model.canExport)
        #expect(model.lastBatchFolder != folder)
        #expect(try NativeCodec.inspect(#require(model.items[1].output)).format == .webp)
    }

    @Test func exportsOnlySelectedStagedResults() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let inputs = ["a.png", "b.png", "c.png", "d.png"].map { root.appendingPathComponent($0) }
        for input in inputs { try image(input) }
        let model = AppModel(preferences: nil); defer { model.cleanup() }
        model.format = .webp
        model.outputFolder = root
        model.add(inputs); try await awaitImport(model)
        let ids = model.items.map(\.id)
        model.start(only: Set(ids.prefix(3))); await model.waitForCompletion()
        await model.exportResults(only: [ids[3]])
        #expect(model.lastBatchFolder == nil && model.canExport)

        await model.exportResults(only: [ids[1]])
        let first = try #require(model.lastBatchFolder)
        #expect(try FileManager.default.contentsOfDirectory(atPath: first.path) == ["b.webp"])
        #expect(model.stagedOutputs(only: Set(ids)).count == 2 && model.canExport)
        #expect(model.stagedOutputs(only: [ids[1], ids[3]]).isEmpty)

        await model.exportResults(only: Set(ids))
        let second = try #require(model.lastBatchFolder)
        #expect(try Set(FileManager.default.contentsOfDirectory(atPath: second.path)) == ["a.webp", "c.webp"])
        #expect(model.items[1].output?.deletingLastPathComponent() == first)
        #expect(model.items[3].output == nil && !model.canExport)
    }

    @Test func reexportsSelectionToAnotherFolderWithoutOverwriting() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let other = root.appendingPathComponent("other", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: false)
        let a = root.appendingPathComponent("same.png"), b = other.appendingPathComponent("same.png")
        try image(a); try image(b, value: 120)
        let model = AppModel(preferences: nil); defer { model.cleanup() }
        model.format = .webp
        model.outputFolder = root
        model.add([a, b]); try await awaitImport(model)
        let ids = model.items.map(\.id)
        model.start(only: [ids[0]]); await model.waitForCompletion()
        await model.exportResults()
        let original = try #require(model.items[0].output)
        let bytes = try Data(contentsOf: original)
        #expect(!model.canExport && model.selectedOutputs(Set(ids)) == [original])

        await model.exportSelected([ids[0]], to: other)
        let copy = try #require(model.items[0].output)
        #expect(copy.deletingLastPathComponent().deletingLastPathComponent() == other)
        #expect(try Data(contentsOf: copy) == bytes)
        model.start(only: [ids[1]]); await model.waitForCompletion()
        let staged = try #require(model.items[1].output)
        let stagedBytes = try Data(contentsOf: staged)
        await model.exportSelected([ids[0]], to: other)
        #expect(model.canExport && model.items[1].output == staged)
        await model.exportSelected(Set(ids), to: other)
        let folder = try #require(model.lastBatchFolder)
        #expect(try Set(FileManager.default.contentsOfDirectory(atPath: folder.path)) == ["same.webp", "same-2.webp"])
        #expect(try Data(contentsOf: original) == bytes)
        #expect(try Data(contentsOf: copy) == bytes)
        #expect(try Data(contentsOf: #require(model.items[1].output)) == stagedBytes)
        #expect(model.outputFolder == root && !model.canExport)
    }

    @Test func automaticConcurrencyUsesCPUAndBatchSize() {
        #expect(AppModel.automaticJobLimit(cpuCount: 14, imageCount: 452) == 14)
        #expect(AppModel.automaticJobLimit(cpuCount: 32, imageCount: 452) == 16)
        #expect(AppModel.automaticJobLimit(cpuCount: 8, imageCount: 452) == 4)
        #expect(AppModel.automaticJobLimit(cpuCount: 4, imageCount: 452) == 2)
        #expect(AppModel.automaticJobLimit(cpuCount: 14, imageCount: 1) == 1)
    }

    @Test func persistsConcurrencyAndTimesCancellation() async throws {
        let suite = "imgcompress-tests-" + UUID().uuidString
        let preferences = try #require(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        #expect(AppModel.concurrencyChoices == [1, 2, 4, 8, 16])
        for legacy in [24, 32] {
            preferences.set(legacy, forKey: "concurrentJobs")
            let capped = AppModel(preferences: preferences)
            #expect(capped.effectiveConcurrentJobs == 16)
            capped.cleanup()
        }
        preferences.set(7, forKey: "concurrentJobs")
        let model = AppModel(preferences: preferences); defer { model.cleanup() }
        #expect(model.concurrentJobs == AppModel.automaticConcurrency)
        model.concurrentJobs = 8
        let restored = AppModel(preferences: preferences); defer { restored.cleanup() }
        #expect(restored.concurrentJobs == 8)
        #expect(!restored.autoExport)
        model.autoExport = true
        let autoExportRestored = AppModel(preferences: preferences); defer { autoExportRestored.cleanup() }
        #expect(autoExportRestored.autoExport)
        restored.concurrentJobs = AppModel.automaticConcurrency
        #expect(preferences.object(forKey: "concurrentJobs") == nil)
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
            let cache = item.input.deletingLastPathComponent().appendingPathComponent("cache")
            #expect(!FileManager.default.fileExists(atPath: cache.path))
            model.clear()
            #expect(model.items.isEmpty)
            #expect(!FileManager.default.fileExists(atPath: item.input.path))
        }
        let second = root.appendingPathComponent("second.png"); try image(second)
        pasteboard.clearContents()
        #expect(pasteboard.writeObjects([input as NSURL, second as NSURL]))
        model.paste(from: pasteboard); try await awaitImport(model)
        #expect(model.validCount == 2)
        model.paste(from: pasteboard); try await awaitImport(model)
        #expect(model.items.count == 2)
        #expect(try Data(contentsOf: input) == png)
        pasteboard.clearContents()
        #expect(pasteboard.setData(png, forType: .png))
        model.paste(from: pasteboard); try await awaitImport(model)
        let temporary = try #require(model.items.last)
        model.selection = [try #require(model.items.first).id, temporary.id]
        model.remove(model.selection)
        #expect(model.items.map(\.input.path) == [second.path])
        #expect(model.selection.isEmpty)
        #expect(try Data(contentsOf: input) == png)
        #expect(!FileManager.default.fileExists(atPath: temporary.input.path))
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
        #expect(model.batchTimingText?.hasPrefix("耗时 ") == true)
        #expect(model.batchTimingText?.contains(" · ") == false)
    }
}
