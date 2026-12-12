import Foundation
import ImageCodecs
public import struct ImageCodecs.EncodeOptions
public import enum ImageCodecs.ImageFormat

public enum CompressionError: Error, LocalizedError {
    case invalidConfiguration, memoryBudgetExceeded(Int, Int), batchLimitExceeded
    public var errorDescription: String? {
        switch self {
        case .invalidConfiguration: "并发、缓存或内存配置无效"
        case .batchLimitExceeded: "单批最多 \(CompressionEngine.maxBatchSize) 个任务"
        case let .memoryBudgetExceeded(required, available): "任务预计需要 \(required) 字节，超出预算 \(available)"
        }
    }
}

public struct EngineConfiguration: Sendable {
    public let workspace: URL
    public let maxConcurrentJobs: Int
    public let memoryBudget: Int
    public let cacheLimit: Int
    public init(workspace: URL, maxConcurrentJobs: Int = 2, memoryBudget: Int = 512 << 20, cacheLimit: Int = 512 << 20) {
        self.workspace = workspace; self.maxConcurrentJobs = maxConcurrentJobs
        self.memoryBudget = memoryBudget; self.cacheLimit = cacheLimit
    }
}

public enum AutomaticFormatPreference: Sendable {
    case webp, source
}

public struct CompressionRequest: Sendable {
    public let input: URL
    public let output: URL
    public let options: EncodeOptions
    public let useCache: Bool
    public let automaticFormatPreference: AutomaticFormatPreference?
    public var automaticFormat: Bool { automaticFormatPreference != nil }
    public init(input: URL, output: URL, options: EncodeOptions = .init(), useCache: Bool = true, automaticFormat: Bool = false) {
        self.init(input: input, output: output, options: options, useCache: useCache,
                  automaticFormatPreference: automaticFormat ? .webp : nil)
    }

    public init(input: URL, output: URL, options: EncodeOptions = .init(), useCache: Bool = true,
                automaticFormatPreference: AutomaticFormatPreference?) {
        self.input = input; self.output = output; self.options = options; self.useCache = useCache
        self.automaticFormatPreference = automaticFormatPreference
    }
}

public enum ProcessingRoute: String, Codable, Sendable { case encoded, cacheHit, coalesced }
public enum CompressionEvent: Sendable { case inspecting, waiting, processing, exporting, finished }
public struct CompressionResult: Codable, Sendable {
    public let output: URL
    public let width: Int
    public let height: Int
    public let inputBytes: Int
    public let outputBytes: Int
    public let route: ProcessingRoute
    public let elapsedMilliseconds: Double
    public let format: ImageFormat
    public let keptOriginal: Bool
}

public enum BatchItemResult: Sendable {
    case success(index: Int, result: CompressionResult)
    case failure(index: Int, message: String)
    public var index: Int {
        switch self { case .success(let index, _), .failure(let index, _): index }
    }
}

private struct Prepared: Sendable {
    let snapshot: URL
    let key: String
    let info: ImageInfo
    let options: EncodeOptions
    let automaticFormat: Bool
}
private struct Flight {
    let id: UUID
    let task: Task<(Artifact, ProcessingRoute), Error>
    var consumers: Int
}

/// GUI / CLI 共用入口。输出必须不存在；错误不会覆盖原文件。
public actor CompressionEngine {
    public static let maxBatchSize = 500

    private let configuration: EngineConfiguration
    private let gate: ResourceGate
    private let inspectGate = ResourceGate(maxJobs: 2, budget: 8 << 20)
    private let cache: DiskCache?
    private var flights: [String: Flight] = [:]

    public init(configuration: EngineConfiguration) throws {
        guard (1...32).contains(configuration.maxConcurrentJobs), configuration.memoryBudget >= 16 << 20,
              configuration.cacheLimit >= 0 else { throw CompressionError.invalidConfiguration }
        self.configuration = configuration
        self.gate = ResourceGate(maxJobs: configuration.maxConcurrentJobs, budget: configuration.memoryBudget)
        try FileManager.default.createDirectory(at: configuration.workspace, withIntermediateDirectories: true)
        self.cache = configuration.cacheLimit == 0 ? nil : try DiskCache(
            directory: configuration.workspace.appendingPathComponent("cache"), limit: configuration.cacheLimit)
    }

    /// 调整编码并发上限；不清除缓存。降低上限时，已运行任务完成后再释放容量。
    /// GUI 在批次之间调用；CLI 可使用相同接口。内存预算仍独立约束实际并发。
    public func setMaxConcurrentJobs(_ count: Int) async throws {
        guard (1...32).contains(count) else { throw CompressionError.invalidConfiguration }
        await gate.setMaxJobs(count)
    }

    /// 从当前占用数重新记录引擎的处理名额峰值。独占引擎的调用方可在批次开始前重置。
    public func resetProcessingPeak() async { await gate.resetPeak() }

    /// 自上次重置以来同时占用的处理名额峰值，包含缓存读取，排除独立的准备与导出阶段。
    public var peakConcurrentJobs: Int { get async { await gate.peakActive } }

    /// 按原始顺序返回结果。单个坏文件不终止整批；调用方取消则停止继续投递。
    public func compressBatch(_ requests: [CompressionRequest],
        onEvent: @escaping @Sendable (Int, CompressionEvent) -> Void = { _, _ in },
        onResult: @escaping @Sendable (BatchItemResult) async -> Void = { _ in }) async throws -> [BatchItemResult] {
        guard requests.count <= Self.maxBatchSize else { throw CompressionError.batchLimitExceeded }
        try Task.checkCancellation()
        let submissionLimit = await gate.maxJobs * 2
        return try await withThrowingTaskGroup(of: BatchItemResult.self) { group in
            var next = 0
            func submit(_ index: Int) {
                group.addTask {
                    do {
                        let result = try await self.compress(requests[index]) { onEvent(index, $0) }
                        return .success(index: index, result: result)
                    } catch is CancellationError { throw CancellationError() }
                    catch { return .failure(index: index, message: error.localizedDescription) }
                }
            }
            for _ in 0..<min(requests.count, submissionLimit) {
                submit(next); next += 1
            }
            var results: [BatchItemResult] = []
            while let result = try await group.next() {
                results.append(result)
                await onResult(result)
                try Task.checkCancellation()
                if next < requests.count { submit(next); next += 1 }
            }
            return results.sorted { $0.index < $1.index }
        }
    }

    public func compress(_ request: CompressionRequest,
                         onEvent: @Sendable (CompressionEvent) -> Void = { _ in }) async throws -> CompressionResult {
        let start = ContinuousClock.now
        try request.options.validate()
        try Task.checkCancellation()
        onEvent(.inspecting)
        let root = configuration.workspace
        let preparation = Task.detached { [inspectGate] in
            try await inspectGate.acquire(4 << 20)
            do {
                let prepared = try Self.prepare(request, root: root)
                await inspectGate.release(4 << 20)
                return prepared
            } catch { await inspectGate.release(4 << 20); throw error }
        }
        let prepared = try await withTaskCancellationHandler { try await preparation.value } onCancel: { preparation.cancel() }
        if Task.isCancelled {
            try? FileManager.default.removeItem(at: prepared.snapshot)
            throw CancellationError()
        }
        let key = prepared.key
        onEvent(.waiting)
        let joined: Bool
        let task: Task<(Artifact, ProcessingRoute), Error>
        let flightID: UUID
        if var flight = flights[key] {
            flightID = flight.id
            flight.consumers += 1; flights[key] = flight; task = flight.task; joined = true
            try? FileManager.default.removeItem(at: prepared.snapshot)
        } else {
            flightID = UUID()
            joined = false
            let cache = request.useCache ? self.cache : nil, gate = self.gate
            task = Task.detached {
                defer { try? FileManager.default.removeItem(at: prepared.snapshot) }
                let bytes = prepared.info.pixels * 24 + prepared.info.bytes * 2 + (16 << 20)
                try await gate.acquire(bytes)
                do {
                    try Task.checkCancellation()
                    let artifact: Artifact
                    let route: ProcessingRoute
                    if let cache, let hit = await cache.materialize(key, to: root.appendingPathComponent(UUID().uuidString + ".result")) {
                        artifact = hit
                        route = .cacheHit
                    } else {
                        artifact = try Self.run(prepared, options: prepared.options, root: root)
                        route = .encoded
                        if let cache {
                            // 缓存是可丢弃的优化；缓存写失败不让成功编码失败。
                            try? await cache.store(artifact, key: key)
                        }
                    }
                    await gate.release(bytes)
                    return (artifact, route)
                } catch { await gate.release(bytes); throw error }
            }
            flights[key] = Flight(id: flightID, task: task, consumers: 1)
        }
        onEvent(.processing)
        // 一个消费者取消不应取消其他消费者；共享编码结束后，各自检查取消再导出。
        do {
            let (artifact, route) = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                Task { await self.cancelIfUnshared(key, id: flightID) }
            }
            do {
                try Task.checkCancellation()
                onEvent(.exporting)
                // 自动模式以真实内容的格式为准；调用方为每个任务预留唯一文件名主体。
                let output = request.automaticFormat
                    ? request.output.deletingPathExtension().appendingPathExtension(artifact.format.fileExtension)
                    : request.output
                let export = Task.detached { try Files.export(artifact.url, to: output) }
                try await withTaskCancellationHandler { try await export.value } onCancel: { export.cancel() }
                release(key, artifact: artifact)
                onEvent(.finished)
                let duration = start.duration(to: .now).components
                return CompressionResult(output: output, width: artifact.width, height: artifact.height,
                    inputBytes: prepared.info.bytes, outputBytes: artifact.bytes, route: joined ? .coalesced : route,
                    elapsedMilliseconds: Double(duration.seconds) * 1000 + Double(duration.attoseconds) / 1e15,
                    format: artifact.format, keptOriginal: artifact.keptOriginal)
            } catch { release(key, artifact: artifact); throw error }
        } catch {
            // 成功编码后的导出异常已经释放；失败的共享任务在这里释放。
            if case .failure = await task.result { release(key, artifact: nil) }
            throw error
        }
    }

    private func cancelIfUnshared(_ key: String, id: UUID) {
        guard let flight = flights[key], flight.id == id, flight.consumers == 1 else { return }
        flight.task.cancel()
    }

    private func release(_ key: String, artifact: Artifact?) {
        guard var flight = flights[key] else { return }
        flight.consumers -= 1
        if flight.consumers == 0 {
            flights.removeValue(forKey: key)
            if let artifact { try? FileManager.default.removeItem(at: artifact.url) }
        } else { flights[key] = flight }
    }

    private nonisolated static func prepare(_ request: CompressionRequest, root: URL) throws -> Prepared {
        _ = try NativeCodec.inspect(request.input)
        let snapshot = root.appendingPathComponent(UUID().uuidString + ".input")
        do {
            // 独立快照保证摘要对应真正编码的字节，不受原文件随后修改影响。
            try FileManager.default.copyItem(at: request.input, to: snapshot)
            let info = try NativeCodec.inspect(snapshot)
            let hash = try Files.digest(snapshot)
            let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
            var resolved = request.automaticFormatPreference.map {
                AutomaticFormatPolicy.options(for: info, quality: request.options.quality,
                                              maxWidth: request.options.maxWidth, preference: $0)
            } ?? request.options
            if resolved.format == .webp { resolved.webpMethod = request.options.webpMethod }
            try resolved.validate()
            let policyKey: String
            switch request.automaticFormatPreference {
            case .source: policyKey = resolved.pngColorQuantization == true ? "auto-v1-optimize-png" : "auto-v2-source"
            case .webp, nil: policyKey = "auto-v2-webp-\(request.automaticFormat)"
            }
            let options = try encoder.encode(resolved) + Data(policyKey.utf8)
            let key = Files.key(Data((hash + NativeCodec.version + String(request.useCache)).utf8) + options)
            return Prepared(snapshot: snapshot, key: key, info: info, options: resolved, automaticFormat: request.automaticFormat)
        } catch { try? FileManager.default.removeItem(at: snapshot); throw error }
    }

    private nonisolated static func run(_ prepared: Prepared, options: EncodeOptions, root: URL) throws -> Artifact {
        let url = root.appendingPathComponent(UUID().uuidString + ".result")
        do {
            try Task.checkCancellation()
            let raster = try NativeCodec.decodeSnapshot(prepared.snapshot, info: prepared.info, maxWidth: options.maxWidth, flatten: options.format == .jpeg)
            try Task.checkCancellation()
            try NativeCodec.encode(raster, to: url, options: options)
            try Task.checkCancellation()
            let info = try NativeCodec.inspect(url)
            guard info.width == raster.width, info.height == raster.height, info.format == options.format else {
                throw CodecError.encodingFailed
            }
            // 无需缩小且重新编码没有收益时，完整保留原文件（包括其色彩与元数据）。
            let source = prepared.info
            let orientedWidth = (5...8).contains(source.orientation) ? source.height : source.width
            let orientedHeight = (5...8).contains(source.orientation) ? source.width : source.height
            let noResize = options.maxWidth == 0 || options.maxWidth >= orientedWidth
            if prepared.automaticFormat && noResize && info.bytes >= source.bytes {
                try FileManager.default.removeItem(at: url)
                try FileManager.default.copyItem(at: prepared.snapshot, to: url)
                return Artifact(url: url, width: orientedWidth, height: orientedHeight,
                                bytes: source.bytes, format: source.format, keptOriginal: true)
            }
            return Artifact(url: url, width: info.width, height: info.height,
                            bytes: info.bytes, format: info.format, keptOriginal: false)
        } catch { try? FileManager.default.removeItem(at: url); throw error }
    }
}
