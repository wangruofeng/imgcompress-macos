import Foundation
import ImageCodecs

struct Artifact: Codable, Sendable {
    let url: URL
    let digest: String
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
    init(directory: URL, limit: Int) throws {
        self.directory = directory; self.limit = limit
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    func materialize(_ key: String, to local: URL) -> Artifact? {
        let json = directory.appendingPathComponent(key + ".json")
        let blob = directory.appendingPathComponent(key + ".blob")
        guard let data = try? Data(contentsOf: json), let saved = try? JSONDecoder().decode(Artifact.self, from: data),
              let size = try? blob.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size == saved.bytes, (try? Files.digest(blob)) == saved.digest else {
            try? FileManager.default.removeItem(at: json); try? FileManager.default.removeItem(at: blob)
            return nil
        }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: json.path)
        guard (try? FileManager.default.copyItem(at: blob, to: local)) != nil else { return nil }
        return Artifact(url: local, digest: saved.digest, width: saved.width, height: saved.height, bytes: saved.bytes, format: saved.format, keptOriginal: saved.keptOriginal)
    }
    func store(_ artifact: Artifact, key: String) throws {
        guard artifact.bytes <= limit else { return }
        let blob = directory.appendingPathComponent(key + ".blob")
        let json = directory.appendingPathComponent(key + ".json")
        if FileManager.default.fileExists(atPath: blob.path) { try FileManager.default.removeItem(at: blob) }
        try FileManager.default.copyItem(at: artifact.url, to: blob)
        try JSONEncoder().encode(artifact).write(to: json, options: .atomic)
        try evict()
    }
    private func evict() throws {
        let files = try FileManager.default.contentsOfDirectory(at: directory,
                    includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])
        let records = files.filter { $0.pathExtension == "json" }.sorted {
            ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) <
            ((try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
        }
        var used = files.filter { $0.pathExtension == "blob" }.reduce(0) {
            $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        for json in records where used > limit {
            let blob = json.deletingPathExtension().appendingPathExtension("blob")
            used -= (try? blob.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            try? FileManager.default.removeItem(at: blob); try? FileManager.default.removeItem(at: json)
        }
    }
}
