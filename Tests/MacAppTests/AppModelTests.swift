import Foundation
import Testing
import ImageCodecs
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
        let model = AppModel(); defer { model.cleanup() }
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
        let model = AppModel(); defer { model.cleanup() }
        model.outputFolder = root; model.add([a, b]); try await awaitImport(model)
        model.start(); await model.waitForCompletion()
        #expect(!model.isRunning && model.items.allSatisfy { $0.state == .done })
        let outputs = model.items.compactMap(\.output)
        #expect(Set(outputs.map(\.lastPathComponent)) == Set(["same.webp", "same-2.webp"]))
        for output in outputs { #expect(try NativeCodec.inspect(output).format == .webp) }
        #expect(try Data(contentsOf: a) == original)
        #expect(model.completedOutputBytes > 0 && model.lastBatchFolder != nil)
    }
    @Test func nonWebPDoesNotApplyStaleLosslessSetting() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("image.png"); try image(file)
        let model = AppModel(); defer { model.cleanup() }
        model.outputFolder = root; model.lossless = true; model.format = .jpeg; model.maxWidth = 16
        model.add([file]); try await awaitImport(model)
        model.start(); await model.waitForCompletion()
        let output = try #require(model.items.first?.output)
        #expect(try NativeCodec.inspect(output).width == 16)
    }
}
