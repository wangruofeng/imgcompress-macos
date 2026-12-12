import AppKit
import Combine
import CompressionCore
import ImageCodecs
import UniformTypeIdentifiers

enum OutputSelection: String, CaseIterable, Identifiable {
    case automatic, automaticSource, webp, jpeg, png
    var id: String { rawValue }
    var fixedFormat: ImageFormat? { ImageFormat(rawValue: rawValue) }
    var automaticFormatPreference: AutomaticFormatPreference? {
        switch self {
        case .automatic: .webp
        case .automaticSource: .source
        case .webp, .jpeg, .png: nil
        }
    }
}

enum ItemState { case ready, processing, done, failed, cancelled }
struct QueueItem: Identifiable {
    let id = UUID()
    let input: URL
    var bytes: Int = 0
    var dimensions = ""
    var inputFormat: ImageFormat?
    var resultFormat: ImageFormat?
    var keptOriginal = false
    var valid = false
    var state: ItemState = .ready
    var message = "待压缩"
    var output: URL?
    var outputBytes: Int?
    var milliseconds: Double?
}

@MainActor final class AppModel: ObservableObject {
    static let shared = AppModel()
    static let automaticConcurrency = 0
    static let concurrencyChoices = [1, 2, 4, 8, 16]
    @Published var comparisonPair: ComparisonPair?
    @Published var items: [QueueItem] = []
    @Published var selection: Set<UUID> = []
    @Published var format: OutputSelection = .automatic
    @Published var fastWebP = false
    var supportsFastWebP: Bool { format == .automatic || (format == .webp && !lossless) }
    @Published var quality = 80.0
    @Published var maxWidth = 0
    @Published var lossless = false
    @Published var autoExport = false {
        didSet { preferences?.set(autoExport, forKey: "autoExport") }
    }
    @Published var concurrentJobs = AppModel.automaticConcurrency {
        didSet {
            if concurrentJobs == Self.automaticConcurrency {
                preferences?.removeObject(forKey: "concurrentJobs")
            } else if Self.concurrencyChoices.contains(concurrentJobs) {
                preferences?.set(concurrentJobs, forKey: "concurrentJobs")
            }
        }
    }
    @Published private(set) var batchDuration: Duration?
    @Published private(set) var batchConcurrentJobs: Int?
    @Published var outputFolder: URL?
    @Published private(set) var lastBatchFolder: URL?
    @Published private(set) var isExporting = false
    @Published var isRunning = false
    @Published var isImporting = false
    @Published var isCancelling = false
    @Published var alert: String?
    @Published var summary = "本机压缩 · 保留原图"
    private var batchSuccessfulCount = 0
    private var batchIDs: Set<UUID> = []
    private var stagedBatchFolder: URL?
    private var work: Task<Void, Never>?
    private let preferences: UserDefaults?
    private let workspace: URL
    private let engine: CompressionEngine?

    init(preferences: UserDefaults? = .standard) {
        self.preferences = preferences
        autoExport = preferences?.bool(forKey: "autoExport") ?? false
        let savedJobs = preferences?.integer(forKey: "concurrentJobs") ?? 0
        switch savedJobs {
        case 24, 32: concurrentJobs = 16
        case _ where Self.concurrencyChoices.contains(savedJobs): concurrentJobs = savedJobs
        default: concurrentJobs = Self.automaticConcurrency
        }
        workspace = FileManager.default.temporaryDirectory.appendingPathComponent("ImgCompressNative-" + UUID().uuidString)
        do {
            let budget = max(512 << 20, min(1536 << 20, Int(ProcessInfo.processInfo.physicalMemory / 8)))
            engine = try CompressionEngine(configuration: .init(workspace: workspace, memoryBudget: budget, cacheLimit: 0))
        } catch { engine = nil; alert = "无法初始化压缩引擎：\(error.localizedDescription)" }
    }
    var validCount: Int { items.filter(\.valid).count }
    var effectiveConcurrentJobs: Int {
        guard concurrentJobs == Self.automaticConcurrency else { return concurrentJobs }
        return Self.automaticJobLimit(cpuCount: ProcessInfo.processInfo.activeProcessorCount, imageCount: validCount)
    }

    static func automaticJobLimit(cpuCount: Int, imageCount: Int) -> Int {
        let cpuLimit: Int
        switch cpuCount {
        case 12...: cpuLimit = min(cpuCount, 16)
        case 8...: cpuLimit = 4
        case 4...: cpuLimit = 2
        default: cpuLimit = 1
        }
        return max(1, min(cpuLimit, imageCount))
    }

    var pendingCount: Int { items.filter { $0.valid && $0.state != .done }.count }
    var batchInputBytes: Int { items.filter { batchIDs.contains($0.id) }.reduce(0) { $0 + $1.bytes } }
    var batchOutputBytes: Int { items.filter { batchIDs.contains($0.id) }.reduce(0) { $0 + ($1.outputBytes ?? 0) } }
    var batchCount: Int { batchIDs.count }
    var doneCount: Int { items.filter { batchIDs.contains($0.id) && ($0.state == .done || $0.state == .failed || $0.state == .cancelled) }.count }
    var canStart: Bool { validCount > 0 && canRemove && engine != nil }
    var inputBytes: Int { items.reduce(0) { $0 + $1.bytes } }
    var completedInputBytes: Int { items.filter { $0.state == .done }.reduce(0) { $0 + $1.bytes } }
    var completedOutputBytes: Int { items.reduce(0) { $0 + ($1.outputBytes ?? 0) } }
    static func bytes(_ value: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .file) }

    var batchTimingText: String? {
        guard let batchDuration else { return nil }
        let parts = batchDuration.components
        let seconds = Double(parts.seconds) + Double(parts.attoseconds) / 1e18
        let elapsed = Self.elapsedTimeText(seconds)
        guard batchSuccessfulCount >= 2 else { return "耗时 \(elapsed)" }
        let average = Self.elapsedTimeText(seconds / Double(batchSuccessfulCount))
        return "总耗时 \(elapsed) · 平均每张 \(average)"
    }

    private static func elapsedTimeText(_ seconds: Double) -> String {
        if seconds < 0.001 { return String(format: "%.2f 毫秒", seconds * 1000) }
        if seconds < 1 { return "\(Int((seconds * 1000).rounded())) 毫秒" }
        return String(format: "%.2f 秒", seconds)
    }

    func chooseImages() {
        guard canRemove else { return }
        let panel = NSOpenPanel()
        panel.title = "添加图片"; panel.prompt = "添加"
        panel.allowsMultipleSelection = true; panel.canChooseDirectories = false
        panel.allowedContentTypes = [.jpeg, .png, .webP]
        if panel.runModal() == .OK { add(panel.urls) }
    }
    func chooseOutput() {
        if let folder = pickExportFolder() { outputFolder = folder }
    }
    func pickExportFolder() -> URL? {
        guard canRemove else { return nil }
        let panel = NSOpenPanel()
        panel.title = "选择导出文件夹"; panel.prompt = "选择"
        panel.message = "每次导出新建结果文件夹。"
        panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.canCreateDirectories = true
        panel.directoryURL = outputFolder
        return panel.runModal() == .OK ? panel.url : nil
    }
    func add(_ urls: [URL]) {
        guard canRemove else { return }
        let existing = Set(items.map { $0.input.standardizedFileURL.path })
        var seen = existing
        let unique = urls.filter { $0.isFileURL && seen.insert($0.standardizedFileURL.path).inserted }
        let limit = CompressionEngine.maxBatchSize
        let accepted = Array(unique.prefix(max(0, limit - items.count)))
        if accepted.count < unique.count { alert = "单批最多添加 \(limit) 张图片，其余图片未添加。" }
        guard !accepted.isEmpty else { return }
        lastBatchFolder = nil
        isImporting = true
        Task {
            let imported = await Task.detached(priority: .userInitiated) {
                accepted.map { url in
                    var item = QueueItem(input: url)
                    do {
                        let info = try NativeCodec.inspect(url)
                        item.valid = true; item.bytes = info.bytes; item.inputFormat = info.format
                        item.dimensions = (5...8).contains(info.orientation) ? "\(info.height) × \(info.width)" : "\(info.width) × \(info.height)"
                    } catch { item.state = .failed; item.message = error.localizedDescription }
                    return item
                }
            }.value
            items.append(contentsOf: imported)
            isImporting = false
            summary = "待压缩 \(pendingCount) 张"
        }
    }
    func paste(from pasteboard: NSPasteboard = .general) {
        guard canRemove else { return }
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            add(urls); return
        }
        if let data = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff),
           let bitmap = NSBitmapImageRep(data: data), let png = bitmap.representation(using: .png, properties: [:]) {
            do {
                let file = workspace.appendingPathComponent("剪贴板-\(UUID().uuidString.prefix(8)).png")
                try png.write(to: file); add([file])
            } catch { alert = error.localizedDescription }
        } else { alert = "剪贴板中没有图片或图片文件。" }
    }
    var canRemove: Bool { !isRunning && !isImporting && !isExporting }
    func stagedOutputs(only ids: Set<UUID>? = nil) -> [URL] {
        guard let stagedBatchFolder else { return [] }
        return items.compactMap { item in
            guard ids?.contains(item.id) ?? true, let output = item.output,
                  output.deletingLastPathComponent() == stagedBatchFolder else { return nil }
            return output
        }
    }
    var canExport: Bool { canRemove && !stagedOutputs().isEmpty }

    func clear() {
        guard canRemove else { return }
        items.removeAll()
        selection.removeAll()
        comparisonPair = nil
        stagedBatchFolder = nil
        lastBatchFolder = nil
        batchDuration = nil
        batchConcurrentJobs = nil
        do {
            let files = FileManager.default
            for file in try files.contentsOfDirectory(at: workspace, includingPropertiesForKeys: nil) {
                try files.removeItem(at: file)
            }
            summary = "已清除列表和本地临时文件。"
        } catch {
            summary = "已清除列表，部分本地临时文件清除失败。"
            alert = error.localizedDescription
        }
    }

    func remove(_ ids: Set<UUID>) {
        guard canRemove, !ids.isEmpty else { return }
        lastBatchFolder = nil
        let removed = items.filter { ids.contains($0.id) }
        items.removeAll { ids.contains($0.id) }
        selection.subtract(ids)
        if let pair = comparisonPair, removed.contains(where: { $0.input == pair.input }) {
            comparisonPair = nil
        }
        var cleanupError: Error?
        for item in removed where item.input.deletingLastPathComponent().standardizedFileURL.path == workspace.standardizedFileURL.path {
            do {
                try FileManager.default.removeItem(at: item.input)
            } catch {
                cleanupError = error
            }
        }
        if items.isEmpty {
            batchDuration = nil
            batchConcurrentJobs = nil
        }
        summary = "已移除 \(removed.count) 张图片。"
        if let cleanupError { alert = cleanupError.localizedDescription }
    }
    func cancel() { isCancelling = true; summary = "当前编码完成后停止"; work?.cancel() }
    func waitForCompletion() async { await work?.value }
    func cleanup() { try? FileManager.default.removeItem(at: workspace) }
    func exportResults(only ids: Set<UUID>? = nil) async {
        guard canRemove else { return }
        let outputs = stagedOutputs(only: ids)
        guard !outputs.isEmpty else { return }
        if outputFolder == nil { chooseOutput() }
        guard let outputFolder else { return }
        await export(outputs, to: outputFolder, ids: ids)
    }

    func selectedOutputs(_ ids: Set<UUID>) -> [URL] {
        items.compactMap { ids.contains($0.id) ? $0.output : nil }
    }

    func exportSelected(_ ids: Set<UUID>, to folder: URL) async {
        guard canRemove else { return }
        let outputs = selectedOutputs(ids)
        guard !outputs.isEmpty else { return }
        await export(outputs, to: folder, ids: ids)
    }

    private func batchFolder(in parent: URL) -> URL {
        let formatter = DateFormatter(); formatter.dateFormat = "yyyyMMdd-HHmmss"
        return parent.appendingPathComponent("ImgCompress-\(formatter.string(from: Date()))-\(UUID().uuidString.prefix(8))", isDirectory: true)
    }

    private func export(_ outputs: [URL], to outputFolder: URL, ids: Set<UUID>?) async {
        let destination = batchFolder(in: outputFolder)
        isExporting = true
        defer { isExporting = false }
        do {
            let exported = try await Task.detached(priority: .userInitiated) {
                let files = FileManager.default
                let temporary = outputFolder.appendingPathComponent(".imgcompress-\(UUID().uuidString)", isDirectory: true)
                try files.createDirectory(at: temporary, withIntermediateDirectories: false)
                defer { try? files.removeItem(at: temporary) }
                var paths: [URL: URL] = [:]
                for output in outputs {
                    var target = temporary.appendingPathComponent(output.lastPathComponent)
                    var suffix = 2
                    while files.fileExists(atPath: target.path) {
                        let stem = output.deletingPathExtension().lastPathComponent
                        target = temporary.appendingPathComponent("\(stem)-\(suffix)").appendingPathExtension(output.pathExtension)
                        suffix += 1
                    }
                    try files.copyItem(at: output, to: target)
                    paths[output] = destination.appendingPathComponent(target.lastPathComponent)
                }
                try files.moveItem(at: temporary, to: destination)
                return paths
            }.value
            for index in items.indices {
                if let output = items[index].output, let path = exported[output] {
                    items[index].output = path
                }
            }
            lastBatchFolder = destination
            if stagedOutputs().isEmpty { stagedBatchFolder = nil }
            let failed = items.filter { $0.valid && $0.state == .failed && (ids?.contains($0.id) ?? true) }.count
            summary = "已导出 \(outputs.count) 张图片" + (failed == 0 ? "" : "，\(failed) 张压缩失败")
        } catch {
            alert = "无法导出结果：\(error.localizedDescription)"
        }
    }

    func start(only selection: Set<UUID>? = nil) {
        guard canStart, let engine else { return }
        let selected: [QueueItem]
        if let selection {
            selected = items.filter { $0.valid && selection.contains($0.id) }
        } else {
            let pending = items.filter { $0.valid && $0.state != .done }
            selected = pending.isEmpty ? items.filter(\.valid) : pending
        }
        guard !selected.isEmpty else { return }
        let ids = selected.map(\.id)
        let selectedIDs = Set(ids)
        do {
            let newFolder = batchFolder(in: workspace)
            let preserveStaged = items.contains {
                !selectedIDs.contains($0.id) && $0.output != nil && $0.output?.deletingLastPathComponent() == stagedBatchFolder
            }
            let folder = preserveStaged ? (stagedBatchFolder ?? newFolder) : newFolder
            if folder == newFolder {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
                if let stagedBatchFolder { try? FileManager.default.removeItem(at: stagedBatchFolder) }
            } else {
                // 仅释放本次重压的暂存文件名，已导出的文件和未选结果均保留。
                for output in selected.compactMap(\.output) where output.deletingLastPathComponent() == folder {
                    try? FileManager.default.removeItem(at: output)
                }
            }
            stagedBatchFolder = folder
            lastBatchFolder = nil
            if let pair = comparisonPair, selected.contains(where: { $0.input == pair.input }) {
                comparisonPair = nil
            }
            let effectiveLossless = format == .webp && lossless
            let options = EncodeOptions(format: format.fixedFormat ?? .webp, quality: Int(quality), maxWidth: effectiveLossless ? 0 : maxWidth, lossless: effectiveLossless,
                                        webpMethod: supportsFastWebP && fastWebP ? 0 : 4)
            let reserved = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            var used = Set(reserved.map { ($0 as NSString).deletingPathExtension.lowercased() })
            let requests = selected.map { item in
                let stem = item.input.deletingPathExtension().lastPathComponent
                // 自动格式为每个输入预留独立名称主体，跨格式同名也不会产生冲突。
                let extensionName = format.fixedFormat?.fileExtension ?? "auto"
                var name = stem
                var number = 2
                while !used.insert(name.lowercased()).inserted {
                    name = "\(stem)-\(number)"; number += 1
                }
                return CompressionRequest(input: item.input, output: folder.appendingPathComponent(name).appendingPathExtension(extensionName), options: options,
                                          automaticFormatPreference: format.automaticFormatPreference)
            }
            for index in items.indices where selectedIDs.contains(items[index].id) {
                items[index].state = .ready; items[index].message = "待压缩"
                items[index].output = nil; items[index].outputBytes = nil; items[index].milliseconds = nil
                items[index].resultFormat = nil; items[index].keptOriginal = false
            }
            let jobs = effectiveConcurrentJobs
            batchIDs = selectedIDs
            batchDuration = nil; batchConcurrentJobs = jobs
            let started = ContinuousClock.now
            isRunning = true; isCancelling = false; summary = "压缩 \(ids.count) 张图片…"
            work = Task {
                do {
                    try await engine.setMaxConcurrentJobs(jobs)
                    _ = try await engine.compressBatch(requests, onEvent: { [weak self] index, event in
                        Task { @MainActor in self?.receive(event, id: ids[index]) }
                    }, onResult: { [weak self] result in
                        await self?.apply(result, ids: ids)
                    })
                    let failed = items.filter { selectedIDs.contains($0.id) && $0.state == .failed }.count
                    summary = failed == 0 ? "已完成" : "已完成，\(failed) 张失败"
                } catch {
                    for index in items.indices where selectedIDs.contains(items[index].id) && (items[index].state == .ready || items[index].state == .processing) {
                        items[index].state = .cancelled; items[index].message = "已停止"
                    }
                    summary = error is CancellationError ? "已停止，保留已完成结果" : error.localizedDescription
                }
                batchSuccessfulCount = items.filter { selectedIDs.contains($0.id) && $0.state == .done }.count
                batchDuration = started.duration(to: .now)
                isRunning = false; isCancelling = false
                if autoExport && !Task.isCancelled { await exportResults(only: selection) }
            }
        } catch { alert = "无法创建临时结果文件夹：\(error.localizedDescription)" }
    }
    private func receive(_ event: CompressionEvent, id: UUID) {
        guard isRunning, let index = items.firstIndex(where: { $0.id == id }),
              items[index].state == .ready || items[index].state == .processing else { return }
        items[index].state = .processing
        switch event {
        case .inspecting: items[index].message = "读取图片"
        case .waiting: items[index].message = "排队中"
        case .processing: items[index].message = "压缩中"
        case .exporting: items[index].message = "暂存中"
        case .finished: items[index].message = "已完成"
        }
    }
    private func apply(_ result: BatchItemResult, ids: [UUID]) {
        guard let index = items.firstIndex(where: { $0.id == ids[result.index] }) else { return }
        switch result {
        case .success(_, let value):
            items[index].state = .done; items[index].message = "已完成"
            items[index].output = value.output; items[index].outputBytes = value.outputBytes
            items[index].milliseconds = value.elapsedMilliseconds
            items[index].resultFormat = value.format; items[index].keptOriginal = value.keptOriginal
        case .failure(_, let message): items[index].state = .failed; items[index].message = message
        }
    }
}
