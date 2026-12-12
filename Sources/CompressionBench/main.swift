import Foundation
import CompressionCore
import ImageCodecs
import Darwin

func milliseconds(_ start: ContinuousClock.Instant) -> Double {
    let c = start.duration(to: .now).components
    return Double(c.seconds) * 1000 + Double(c.attoseconds) / 1e15
}

func emit<T: Encodable>(_ value: T) throws {
    let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try FileHandle.standardOutput.write(contentsOf: encoder.encode(value) + Data([10]))
}

struct EncodeMeasurement: Codable {
    let backend: String
    let version: String
    let width: Int
    let height: Int
    let samplesMilliseconds: [Double]
    let outputBytes: Int
    let peakRSSBytes: Int
}

@main struct Bench {
    static func main() async {
        do { try await run(Array(CommandLine.arguments.dropFirst())) }
        catch {
            try? FileHandle.standardError.write(contentsOf: Data(("\(error.localizedDescription)\n").utf8))
            exit(1)
        }
    }
    static func run(_ arguments: [String]) async throws {
        let fast = arguments.first == "--fast-webp"
        let args = fast ? Array(arguments.dropFirst()) : arguments
        let method = fast ? 0 : 4
        guard let command = args.first else { throw BenchError.usage }
        switch command {
        case "generate":
            guard args.count == 2 else { throw BenchError.usage }
            let dir = URL(fileURLWithPath: args[1]); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let fixtures: [(String, Int, Int, Bool)] = [("gradient", 1600, 1000, false), ("alpha", 1200, 800, true), ("large", 4000, 3000, false)]
            for (name, w, h, alpha) in fixtures {
                var pixels = [UInt8](repeating: 0, count: w * h * 4)
                var seed: UInt32 = 42
                for p in 0..<(w * h) {
                    seed = seed &* 1664525 &+ 1013904223
                    let x = p % w, y = p / w
                    pixels[p * 4] = UInt8((Double(x) / 9 + Double(seed & 31)).truncatingRemainder(dividingBy: 256))
                    pixels[p * 4 + 1] = UInt8((Double(y) / 6 + Double((seed >> 5) & 31)).truncatingRemainder(dividingBy: 256))
                    pixels[p * 4 + 2] = UInt8((Double(x + y) / 12 + Double((seed >> 10) & 31)).truncatingRemainder(dividingBy: 256))
                    pixels[p * 4 + 3] = alpha ? UInt8(x % 256) : 255
                }
                let raster = Raster(rgba: pixels, width: w, height: h)
                try Data(pixels).write(to: dir.appendingPathComponent(name + ".rgba"))
                try NativeCodec.encode(raster, to: dir.appendingPathComponent(name + ".png"), options: .init(format: .png))
                if !alpha { try NativeCodec.encode(raster, to: dir.appendingPathComponent(name + ".jpg"), options: .init(format: .jpeg, quality: 90)) }
            }
            try emit(["status": "generated", "directory": dir.path])
        case "encode-rgba":
            guard args.count == 6, let w = Int(args[2]), let h = Int(args[3]), let repeats = Int(args[5]),
                  w > 0, h > 0, w <= 40_000_000 / h, (1...20).contains(repeats) else { throw BenchError.usage }
            let bytes = try Data(contentsOf: URL(fileURLWithPath: args[1]))
            let raster = Raster(rgba: Array(bytes), width: w, height: h)
            let destination = URL(fileURLWithPath: args[4])
            try NativeCodec.encode(raster, to: destination, options: .init(webpMethod: method))
            var samples: [Double] = []
            for _ in 0..<repeats {
                let start = ContinuousClock.now
                try NativeCodec.encode(raster, to: destination, options: .init(webpMethod: method))
                samples.append(milliseconds(start))
            }
            var usage = rusage(); getrusage(RUSAGE_SELF, &usage)
            try emit(EncodeMeasurement(backend: "native-libwebp", version: NativeCodec.version, width: w, height: h,
                samplesMilliseconds: samples, outputBytes: try destination.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0,
                peakRSSBytes: usage.ru_maxrss))
        case "compress":
            guard args.count == 6, let maxWidth = Int(args[4]) else { throw BenchError.usage }
            guard args[3] == "auto" || ImageFormat(rawValue: args[3]) != nil else { throw BenchError.usage }
            let format = ImageFormat(rawValue: args[3]) ?? .webp
            let destination = URL(fileURLWithPath: args[2])
            let engine = try CompressionEngine(configuration: .init(workspace: URL(fileURLWithPath: args[5])))
            let result = try await engine.compress(.init(input: URL(fileURLWithPath: args[1]), output: destination,
                                                        options: .init(format: format, maxWidth: maxWidth, webpMethod: method), automaticFormat: args[3] == "auto"))
            try emit(result)
        case "batch":
            guard args.count == 5, let count = Int(args[3]), (1...200).contains(count), let jobs = Int(args[4]) else { throw BenchError.usage }
            let dir = URL(fileURLWithPath: args[2]); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let engine = try CompressionEngine(configuration: .init(workspace: dir.appendingPathComponent("engine"), maxConcurrentJobs: jobs))
            let requests = (0..<count).map { i in
                CompressionRequest(input: URL(fileURLWithPath: args[1]), output: dir.appendingPathComponent("\(i).webp"), options: .init(webpMethod: method))
            }
            let batch = try await engine.compressBatch(requests)
            let results = try batch.map { item -> CompressionResult in
                switch item {
                case .success(_, let result): return result
                case .failure(_, let message): throw NSError(domain: "CompressionBench", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
                }
            }
            try emit(results)
        case "compare":
            guard args.count == 3 else { throw BenchError.usage }
            let a = try NativeCodec.decode(URL(fileURLWithPath: args[1]))
            let b = try NativeCodec.decode(URL(fileURLWithPath: args[2]))
            guard a.width == b.width, a.height == b.height else { throw CodecError.invalidImage }
            var squared = 0.0, maxError = 0
            for i in a.rgba.indices {
                let delta = Int(a.rgba[i]) - Int(b.rgba[i]); maxError = max(maxError, abs(delta)); squared += Double(delta * delta)
            }
            let mse = squared / Double(a.rgba.count)
            try emit(["mse": mse, "maxChannelError": Double(maxError), "psnr": mse == 0 ? 999 : 10 * log10(255 * 255 / mse)])
        default: throw BenchError.usage
        }
    }
    enum BenchError: Error, LocalizedError {
        case usage
        var errorDescription: String? {
            "用法：compression-bench [--fast-webp] generate DIR | encode-rgba INPUT W H OUTPUT REPEATS | compress INPUT OUTPUT auto|jpeg|png|webp MAX_WIDTH WORKSPACE | batch INPUT DIR COUNT JOBS | compare IMAGE_A IMAGE_B"
        }
    }
}
