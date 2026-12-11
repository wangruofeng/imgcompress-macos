import Foundation
import Testing
@testable import CLIKit

struct CLITests {
    @Test func validatesArguments() throws {
        let options = try CLIOptions(["a.png", "-o", "out", "-j", "8", "--json"])
        #expect(options.jobs == 8 && options.format == "auto" && options.json)
        for args in [["a"], ["a", "-o"], ["a", "-o", "out", "-j", "3"], ["a", "-o", "out", "--quality", "101"], ["a", "-o", "out", "--format", "gif"]] {
            #expect(throws: (any Error).self) { try CLIOptions(args) }
        }
        #expect(try CLIOptions(["-o", "out", "--", "-image.png"]).inputs == ["-image.png"])
        let source = try CLIOptions(["a.png", "-o", "out", "--format", "auto-source"])
        #expect(source.automaticFormatPreference == .source)
        let lossless = try CLIOptions(["a.png", "-o", "out", "--lossless", "--format", "webp"])
        #expect(lossless.lossless && lossless.automaticFormatPreference == nil)
        for format in ["auto", "auto-source", "jpeg", "png"] {
            #expect(throws: (any Error).self) {
                try CLIOptions(["a.png", "-o", "out", "--format", format, "--lossless"])
            }
        }
    }
    @Test func directoryTraversalAndDeduplication() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let sub = root.appendingPathComponent("sub")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        for path in ["a.PNG", "ignore.txt", "sub/b.webp"] { try Data().write(to: root.appendingPathComponent(path)) }
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("loop"), withDestinationURL: root)
        #expect(try CLIOptions([root.path, root.appendingPathComponent("a.PNG").path, "-o", "out"]).files().count == 1)
        #expect(try CLIOptions([root.path, "-o", "out", "-r"]).files().count == 2)
    }
    @Test func isolatesFailuresAndRetainsSmallOriginal() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("tiny.png"), bad = root.appendingPathComponent("bad.png")
        let bytes = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGOo1nVuAAADfgFs8Y3y6wAAAABJRU5ErkJggg==")!
        try bytes.write(to: source); try Data("invalid".utf8).write(to: bad)
        let options = try CLIOptions([source.path, bad.path, "-o", root.appendingPathComponent("out").path])
        let report = try await CLI.run(options, files: options.files())
        #expect(report.succeeded == 1 && report.failed == 1)
        let result = try #require(report.items.first?.result)
        #expect(result.keptOriginal && result.format == .png)
        #expect(try Data(contentsOf: result.output) == bytes)
        #expect(try Data(contentsOf: source) == bytes)
    }
}
