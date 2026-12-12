import Foundation
import ImageCodecs

struct Artifact: Codable, Sendable {
    let url: URL
    var digest: String? = nil
    let width: Int
    let height: Int
    let bytes: Int
    let format: ImageFormat
    let keptOriginal: Bool
}

/// 每个 Engine 使用独立缓存目录；跨进程共享锁在 CLI 产品阶段实现。
actor DiskCache {
    let directory: URL
    let limit: Int
    // 每个引擎独占目录。删除和替换只会高估用量，触及上限时再核对磁盘。
    private var estimatedBytes: Int?
    init(directory: URL, limit: Int) throws {
        self.directory = directory; self.limit = limit
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    func materialize(_ key: String, to local: URL) -> Artifact? {
        let json = directory.appendingPathComponent(key + ".json")
        let blob = directory.appendingPathComponent(key + ".blob")
        guard let data = try? Data(contentsOf: json), let saved = try? JSONDecoder().decode(Artifact.self, from: data),
              let size = try? blob.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size == saved.bytes, let digest = saved.digest, (try? Files.digest(blob)) == digest else {
            try? FileManager.default.removeItem(at: json); try? FileManager.default.removeItem(at: blob)
            return nil
        }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: json.path)
        guard (try? FileManager.default.copyItem(at: blob, to: local)) != nil else { return nil }
        return Artifact(url: local, digest: saved.digest, width: saved.width, height: saved.height, bytes: saved.bytes, format: saved.format, keptOriginal: saved.keptOriginal)
    }
    func store(_ artifact: Artifact, key: String) throws {
        guard artifact.bytes <= limit else { return }
        var artifact = artifact
        artifact.digest = try Files.digest(artifact.url)
        let blob = directory.appendingPathComponent(key + ".blob")
        let json = directory.appendingPathComponent(key + ".json")
        if FileManager.default.fileExists(atPath: blob.path) { try FileManager.default.removeItem(at: blob) }
        try FileManager.default.copyItem(at: artifact.url, to: blob)
        if let used = estimatedBytes { estimatedBytes = used + artifact.bytes }
        try JSONEncoder().encode(artifact).write(to: json, options: .atomic)
        if let estimatedBytes, estimatedBytes <= limit { return }
        try evict()
    }
    private func evict() throws {
        let files = try FileManager.default.contentsOfDirectory(at: directory,
                    includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])
        var used = try files.filter { $0.pathExtension == "blob" }.reduce(0) {
            $0 + (try $1.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
        }
        estimatedBytes = used
        guard used > limit else { return }
        let records = files.filter { $0.pathExtension == "json" }.sorted {
            ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) <
            ((try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
        }
        for json in records where used > limit {
            let blob = json.deletingPathExtension().appendingPathExtension("blob")
            let size = (try? blob.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            if (try? FileManager.default.removeItem(at: blob)) != nil { used -= size }
            try? FileManager.default.removeItem(at: json)
        }
        estimatedBytes = used
    }
}
