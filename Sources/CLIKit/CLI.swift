import Foundation
import CompressionCore
import ImageCodecs
import Darwin

struct CLIError: Error, LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
struct CLIOptions {
    var inputs: [String] = []
    var output: String?
    var jobs = 2
    var quality = 80
    var maxWidth = 0
    var recursive = false
    var json = false
    var format = "auto"
    var lossless = false
    var automaticFormatPreference: AutomaticFormatPreference? {
        switch format {
        case "auto": .webp
        case "auto-source": .source
        default: nil
        }
    }
    static let help = """
    用法：imgcompress INPUT... -o OUTPUT_DIR [选项]
    支持静态 JPEG、PNG、WebP；输入可为文件或目录。
      -o, --output DIR   输出根目录，每次新建独立结果目录（必填）
      -j, --jobs N       并发上限：1、2、4、8、16、24、32（默认 2）
      -q, --quality N    质量 1–100（默认 80）
      --format FORMAT   auto、auto-source、webp、jpeg、png（默认 auto）
      --lossless        WebP 无损编码，保留原尺寸（需 --format webp）
      --max-width N     最大宽度，0 为原尺寸（默认 0）
      -r, --recursive   递归扫描输入目录；跳过隐藏项和符号链接
      --json            输出 JSON 结果，供脚本使用
      -h, --help        显示帮助
      --                后续参数均按输入路径解析
    auto 优先 WebP。auto-source 保留源格式，PNG 按画质有损优化并保留原尺寸。
    两种自动模式在无需缩小时，若结果未变小则保留原文件。
    退出码：0 全部成功；1 文件处理或运行失败；2 参数或输入清单错误。
    """
    init(_ args: [String]) throws {
        var i = 0; var positional = false
        func value(_ flag: String) throws -> String {
            i += 1
            guard i < args.count else { throw CLIError(message: "\(flag) 缺少值") }
            return args[i]
        }
        while i < args.count {
            let arg = args[i]
            if positional { inputs.append(arg) }
            else {
                switch arg {
                case "--": positional = true
                case "-o", "--output": output = try value(arg)
                case "-j", "--jobs":
                    guard let n = Int(try value(arg)), [1,2,4,8,16,24,32].contains(n) else { throw CLIError(message: "并发必须为 1、2、4、8、16、24、32") }; jobs = n
                case "-q", "--quality":
                    guard let n = Int(try value(arg)), (1...100).contains(n) else { throw CLIError(message: "质量必须为 1–100") }; quality = n
                case "--max-width":
                    guard let n = Int(try value(arg)), n >= 0 else { throw CLIError(message: "最大宽度必须为非负整数") }; maxWidth = n
                case "--format":
                    format = try value(arg)
                    guard ["auto", "auto-source", "webp", "jpeg", "png"].contains(format) else { throw CLIError(message: "格式必须为 auto、auto-source、webp、jpeg、png") }
                case "--lossless": lossless = true
                case "-r", "--recursive": recursive = true
                case "--json": json = true
                default:
                    guard !arg.hasPrefix("-") else { throw CLIError(message: "未知选项：\(arg)") }
                    inputs.append(arg)
                }
            }
            i += 1
        }
        guard !inputs.isEmpty, let output, !output.isEmpty else { throw CLIError(message: "至少指定一个输入和 -o 输出目录") }
        guard !lossless || format == "webp" else { throw CLIError(message: "--lossless 需要与 --format webp 一起使用") }
    }
    func files() throws -> [URL] {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
        var files: [URL] = []; var seen = Set<String>()
        func append(_ url: URL) throws {
            let path = url.standardizedFileURL.path
            if seen.insert(path).inserted { files.append(url.standardizedFileURL) }
            guard files.count <= 10_000 else { throw CLIError(message: "一次最多处理 10000 个文件，请拆分输入") }
        }
        func visit(_ url: URL, explicit: Bool) throws {
            let info = try url.resourceValues(forKeys: keys)
            if info.isSymbolicLink == true {
                if explicit { throw CLIError(message: "不接受符号链接：\(url.path)") }; return
            }
            if info.isDirectory == true {
                for child in try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]).sorted(by: { $0.path < $1.path }) {
                    let properties = try child.resourceValues(forKeys: keys)
                    if properties.isDirectory == true && !recursive { continue }
                    try visit(child, explicit: false)
                }
            } else if info.isRegularFile == true {
                if explicit || ["jpg","jpeg","png","webp"].contains(url.pathExtension.lowercased()) { try append(url) }
            } else if explicit { throw CLIError(message: "输入不是普通文件或目录：\(url.path)") }
        }
        for input in inputs { try visit(URL(fileURLWithPath: input), explicit: true) }
        guard !files.isEmpty else { throw CLIError(message: "没有找到支持的图片文件") }
        return files
    }
}

struct ItemReport: Codable {
    let input: String
    let result: CompressionResult?
    let error: String?
}
struct Report: Codable {
    let directory: String
    let jobs: Int
    let elapsedSeconds: Double
    let succeeded: Int
    let failed: Int
    let inputBytes: Int
    let outputBytes: Int
    let items: [ItemReport]
}

public enum CLI {
    public static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        if args.isEmpty || args == ["--help"] || args == ["-h"] { print(CLIOptions.help); return }
        let options: CLIOptions
        let files: [URL]
        do { options = try CLIOptions(args); files = try options.files() }
        catch { fail(error, code: 2) }
        do {
            let report = try await run(options, files: files)
            if options.json {
                let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try FileHandle.standardOutput.write(contentsOf: encoder.encode(report) + Data([10]))
            } else {
                for item in report.items {
                    if let result = item.result {
                        print("\(item.input) → \(result.output.path) [\(result.inputBytes) → \(result.outputBytes) 字节\(result.keptOriginal ? "，保留原文件" : "")]")
                    } else { stderr("失败：\(item.input)：\(item.error ?? "未知错误")") }
                }
                print(String(format: "完成 %d，失败 %d；总耗时 %.2f 秒；并发上限 %d", report.succeeded, report.failed, report.elapsedSeconds, report.jobs))
                print("结果目录：\(report.directory)")
            }
            if report.failed > 0 { exit(1) }
        } catch { fail(error, code: 1) }
    }
    static func stderr(_ text: String) { try? FileHandle.standardError.write(contentsOf: Data((text + "\n").utf8)) }
    static func fail(_ error: Error, code: Int32) -> Never { stderr(error.localizedDescription); exit(code) }
    static func run(_ options: CLIOptions, files: [URL]) async throws -> Report {
        let fm = FileManager.default
        let workspace = fm.temporaryDirectory.appendingPathComponent("imgcompress-cli-" + UUID().uuidString)
        defer { try? fm.removeItem(at: workspace) }
        let outputRoot = URL(fileURLWithPath: options.output!).standardizedFileURL
        try fm.createDirectory(at: outputRoot, withIntermediateDirectories: true)
        let directory = outputRoot.appendingPathComponent("ImgCompress-" + UUID().uuidString)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false)
        let budget = max(512 << 20, min(1536 << 20, Int(ProcessInfo.processInfo.physicalMemory / 8)))
        let engine = try CompressionEngine(configuration: .init(workspace: workspace, maxConcurrentJobs: options.jobs, memoryBudget: budget, cacheLimit: 0))
        let format = ImageFormat(rawValue: options.format) ?? .webp
        let preference = options.automaticFormatPreference
        let encodeOptions = EncodeOptions(format: format, quality: options.quality,
                                          maxWidth: options.lossless ? 0 : options.maxWidth, lossless: options.lossless)
        var used = Set<String>()
        let requests = files.map { file -> CompressionRequest in
            let stem = file.deletingPathExtension().lastPathComponent
            var name = stem; var number = 2
            while !used.insert(name.lowercased()).inserted { name = "\(stem)-\(number)"; number += 1 }
            let output = directory.appendingPathComponent(name).appendingPathExtension(preference == nil ? format.fileExtension : "auto")
            return CompressionRequest(input: file, output: output, options: encodeOptions, automaticFormatPreference: preference)
        }
        let start = ContinuousClock.now
        var items: [ItemReport] = []
        // 每段投递 200 项；全程共用一个引擎与并发预算。
        for offset in stride(from: 0, to: requests.count, by: 200) {
            let batch = Array(requests[offset..<min(offset + 200, requests.count)])
            for item in try await engine.compressBatch(batch) {
                switch item {
                case .success(let index, let result): items.append(.init(input: files[offset + index].path, result: result, error: nil))
                case .failure(let index, let message): items.append(.init(input: files[offset + index].path, result: nil, error: message))
                }
            }
        }
        let elapsed = start.duration(to: .now).components
        let results = items.compactMap(\.result)
        return Report(directory: directory.path, jobs: options.jobs, elapsedSeconds: Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18,
            succeeded: results.count, failed: items.count - results.count,
            inputBytes: results.reduce(0) { $0 + $1.inputBytes }, outputBytes: results.reduce(0) { $0 + $1.outputBytes }, items: items)
    }
}
