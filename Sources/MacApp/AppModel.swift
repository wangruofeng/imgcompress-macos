import AppKit
import Combine
import CompressionCore
import ImageCodecs
import UniformTypeIdentifiers

enum ItemState { case ready, processing, done, failed, cancelled }
struct QueueItem: Identifiable {
    let id = UUID()
    let input: URL
    var bytes: Int = 0
    var dimensions = ""
    var valid = false
    var state: ItemState = .ready
    var message = "等待处理"
    var output: URL?
    var outputBytes: Int?
    var milliseconds: Double?
}

@MainActor final class AppModel: ObservableObject {
    static let shared = AppModel()
    @Published var items: [QueueItem] = []
    @Published var format: ImageFormat = .webp
    @Published var quality = 80.0
    @Published var maxWidth = 0
    @Published var lossless = false
    @Published var outputFolder: URL?
    @Published var lastBatchFolder: URL?
    @Published var isRunning = false
    @Published var isImporting = false
    @Published var isCancelling = false
    @Published var alert: String?
    @Published var summary = "图片仅在本机处理，原文件保持不变。"
    private var work: Task<Void, Never>?
    private let workspace: URL
    private let engine: CompressionEngine?

    init() {
        workspace = FileManager.default.temporaryDirectory.appendingPathComponent("ImgCompressNative-" + UUID().uuidString)
        do {
            let budget = max(512 << 20, min(1536 << 20, Int(ProcessInfo.processInfo.physicalMemory / 8)))
            engine = try CompressionEngine(configuration: .init(workspace: workspace, memoryBudget: budget))
        } catch { engine = nil; alert = "无法初始化压缩引擎：\(error.localizedDescription)" }
    }
    var validCount: Int { items.filter(\.valid).count }
    var doneCount: Int { items.filter { $0.valid && ($0.state == .done || $0.state == .failed || $0.state == .cancelled) }.count }
    var canStart: Bool { validCount > 0 && !isRunning && !isImporting && engine != nil }
    var inputBytes: Int { items.reduce(0) { $0 + $1.bytes } }
    var completedInputBytes: Int { items.filter { $0.state == .done }.reduce(0) { $0 + $1.bytes } }
    var completedOutputBytes: Int { items.reduce(0) { $0 + ($1.outputBytes ?? 0) } }
    static func bytes(_ value: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .file) }

    func chooseImages() {
        guard !isRunning && !isImporting else { return }
        let panel = NSOpenPanel()
        panel.title = "添加图片"; panel.prompt = "添加"
        panel.allowsMultipleSelection = true; panel.canChooseDirectories = false
        panel.allowedContentTypes = [.jpeg, .png, .webP]
        if panel.runModal() == .OK { add(panel.urls) }
    }
    func chooseOutput() {
        guard !isRunning else { return }
        let panel = NSOpenPanel()
        panel.title = "选择保存位置"; panel.prompt = "选择文件夹"
        panel.message = "每次处理会新建一个结果文件夹，不会覆盖原文件。"
        panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.canCreateDirectories = true
        panel.directoryURL = outputFolder
        if panel.runModal() == .OK { outputFolder = panel.url }
    }
    func add(_ urls: [URL]) {
        guard !isRunning && !isImporting else { return }
        let existing = Set(items.map { $0.input.standardizedFileURL.path })
        var seen = existing
        let unique = urls.filter { $0.isFileURL && seen.insert($0.standardizedFileURL.path).inserted }
        let accepted = Array(unique.prefix(max(0, 200 - items.count)))
        if accepted.count < unique.count { alert = "单批最多添加 200 张图片，其余图片未添加。" }
        guard !accepted.isEmpty else { return }
        isImporting = true
        Task {
            let imported = await Task.detached(priority: .userInitiated) {
                accepted.map { url in
                    var item = QueueItem(input: url)
                    do {
                        let info = try NativeCodec.inspect(url)
                        item.valid = true; item.bytes = info.bytes; item.dimensions = "\(info.width) × \(info.height)"
                    } catch { item.state = .failed; item.message = error.localizedDescription }
                    return item
                }
            }.value
            items.append(contentsOf: imported)
            isImporting = false
            summary = "已添加 \(validCount) 张可处理图片。"
        }
    }
    func paste() {
        guard !isRunning && !isImporting else { return }
        if let urls = NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            add(urls); return
        }
        if let data = NSPasteboard.general.data(forType: .png) ?? NSPasteboard.general.data(forType: .tiff),
           let bitmap = NSBitmapImageRep(data: data), let png = bitmap.representation(using: .png, properties: [:]) {
            do {
                let file = workspace.appendingPathComponent("剪贴板-\(UUID().uuidString.prefix(8)).png")
                try png.write(to: file); add([file])
            } catch { alert = error.localizedDescription }
        } else { alert = "剪贴板中没有图片或图片文件。" }
    }
    func clear() { guard !isRunning && !isImporting else { return }; items.removeAll(); summary = "图片仅在本机处理，原文件保持不变。" }
    func remove(_ id: UUID) { guard !isRunning else { return }; items.removeAll { $0.id == id } }
    func cancel() { isCancelling = true; summary = "正在停止，当前编码完成后退出。"; work?.cancel() }
    func waitForCompletion() async { await work?.value }
    func cleanup() { try? FileManager.default.removeItem(at: workspace) }
    func revealResults() { if let lastBatchFolder { NSWorkspace.shared.open(lastBatchFolder) } }

    func start() {
        guard canStart, let engine else { return }
        if outputFolder == nil { chooseOutput() }
        guard let outputFolder else { return }
        do {
            let formatter = DateFormatter(); formatter.dateFormat = "yyyyMMdd-HHmmss"
            let folder = outputFolder.appendingPathComponent("ImgCompress-\(formatter.string(from: Date()))-\(UUID().uuidString.prefix(4))")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            lastBatchFolder = folder
            let effectiveLossless = format == .webp && lossless
            let options = EncodeOptions(format: format, quality: Int(quality), maxWidth: effectiveLossless ? 0 : maxWidth, lossless: effectiveLossless)
            var used = Set<String>()
            let selected = items.filter(\.valid)
            let ids = selected.map(\.id)
            let requests = selected.map { item in
                let stem = item.input.deletingPathExtension().lastPathComponent
                var name = stem + "." + format.fileExtension
                var number = 2
                while !used.insert(name.lowercased()).inserted {
                    name = "\(stem)-\(number).\(format.fileExtension)"; number += 1
                }
                return CompressionRequest(input: item.input, output: folder.appendingPathComponent(name), options: options)
            }
            for index in items.indices where items[index].valid {
                items[index].state = .ready; items[index].message = "等待处理"
                items[index].output = nil; items[index].outputBytes = nil; items[index].milliseconds = nil
            }
            isRunning = true; isCancelling = false; summary = "正在处理 \(ids.count) 张图片…"
            work = Task {
                do {
                    _ = try await engine.compressBatch(requests, onEvent: { [weak self] index, event in
                        Task { @MainActor in self?.receive(event, id: ids[index]) }
                    }, onResult: { [weak self] result in
                        await self?.apply(result, ids: ids)
                    })
                    let failed = items.filter { $0.valid && $0.state == .failed }.count
                    summary = failed == 0 ? "处理完成，已保存到结果文件夹。" : "处理完成，\(failed) 张图片失败，可查看对应原因。"
                } catch {
                    for index in items.indices where items[index].valid && (items[index].state == .ready || items[index].state == .processing) {
                        items[index].state = .cancelled; items[index].message = "已停止"
                    }
                    summary = error is CancellationError ? "已停止，完成的图片已保留。" : error.localizedDescription
                }
                isRunning = false; isCancelling = false
            }
        } catch { alert = "无法创建结果文件夹：\(error.localizedDescription)" }
    }
    private func receive(_ event: CompressionEvent, id: UUID) {
        guard isRunning, let index = items.firstIndex(where: { $0.id == id }),
              items[index].state == .ready || items[index].state == .processing else { return }
        items[index].state = .processing
        switch event {
        case .inspecting: items[index].message = "读取图片"
        case .waiting: items[index].message = "排队中"
        case .processing: items[index].message = "处理中"
        case .exporting: items[index].message = "保存中"
        case .finished: items[index].message = "已保存"
        }
    }
    private func apply(_ result: BatchItemResult, ids: [UUID]) {
        guard let index = items.firstIndex(where: { $0.id == ids[result.index] }) else { return }
        switch result {
        case .success(_, let value):
            items[index].state = .done; items[index].message = "已完成"
            items[index].output = value.output; items[index].outputBytes = value.outputBytes
            items[index].milliseconds = value.elapsedMilliseconds
        case .failure(_, let message): items[index].state = .failed; items[index].message = message
        }
    }
}
