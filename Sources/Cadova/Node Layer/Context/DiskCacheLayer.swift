import Foundation
import CryptoKit

internal actor DiskCacheLayer {
    let baseDirectory: URL
    private let maxBytes: Int
    private let maxBlobBytes: Int

    init(persistentCache: PersistentCache) throws {
        self.baseDirectory = persistentCache.directory
            .appendingPathComponent("v1", isDirectory: true)
            .appendingPathComponent("3d", isDirectory: true)
        self.maxBytes = persistentCache.maxBytes
        self.maxBlobBytes = persistentCache.maxBlobBytes
        try FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        // Run eviction off the init critical path so it can't block the first build.
        let directory = self.baseDirectory
        let budget = self.maxBytes
        Task.detached(priority: .background) {
            Self.evictIfNeeded(in: directory, budget: budget)
        }
    }

    private static func evictIfNeeded(in baseDirectory: URL, budget: Int) {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        guard let all = try? fm.contentsOfDirectory(at: baseDirectory, includingPropertiesForKeys: Array(keys)) else { return }
        // Skip in-flight `.mesh.tmp-<uuid>` writes and any non-cache files that
        // happen to share the directory — deleting a tmp file mid-write would
        // race with an atomic-rename from another process.
        var files = all.filter { $0.pathExtension == "mesh" }
        files.sort { a, b in
            let ta = (try? a.resourceValues(forKeys: keys).contentModificationDate) ?? .distantPast
            let tb = (try? b.resourceValues(forKeys: keys).contentModificationDate) ?? .distantPast
            return ta < tb
        }
        var total = files.reduce(0) { sum, url in
            sum + ((try? url.resourceValues(forKeys: keys).fileSize) ?? 0)
        }
        for url in files where total > budget {
            let size = (try? url.resourceValues(forKeys: keys).fileSize) ?? 0
            try? fm.removeItem(at: url)
            total -= size
        }
    }

    func read(key: String) -> MeshBlob3D? {
        let url = url(for: key)
        // Skip oversized blobs without paying for the disk read: hydrating
        // them costs nearly as much as fresh evaluation.
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
           size > maxBlobBytes {
            return nil
        }
        guard let data = try? Data(contentsOf: url) else { return nil }
        do {
            let blob = try MeshBlobCoder.decode(data)
            // Touch the file's modification date so `evictIfNeeded` treats this
            // as a recently-used entry. Without this, the LRU proxy evicts the
            // entries we keep reading.
            try? FileManager.default.setAttributes(
                [.modificationDate: Date()],
                ofItemAtPath: url.path
            )
            return blob
        } catch {
            logger.warning("Persistent cache: failed to decode \(url.lastPathComponent): \(error). Discarding.")
            try? FileManager.default.removeItem(at: url)
            return nil
        }
    }

    func write(key: String, blob: MeshBlob3D) {
        let url = url(for: key)
        let tmp = url.appendingPathExtension("tmp-\(UUID().uuidString)")
        let data = MeshBlobCoder.encode(blob)
        if data.count > maxBlobBytes {
            logger.debug("Persistent cache: skipping write for \(key.prefix(8))… (\(data.count) > \(maxBlobBytes) bytes)")
            return
        }
        do {
            try data.write(to: tmp, options: .atomic)
            try FileManager.default.replaceItem(at: url, withItemAt: tmp,
                                                backupItemName: nil, options: [], resultingItemURL: nil)
        } catch CocoaError.fileNoSuchFile {
            // replaceItem requires the destination to exist; on first write fall back to move.
            do {
                try FileManager.default.moveItem(at: tmp, to: url)
            } catch {
                logger.warning("Persistent cache: failed to move \(tmp.lastPathComponent) to \(url.lastPathComponent): \(error)")
                try? FileManager.default.removeItem(at: tmp)
            }
        } catch {
            logger.warning("Persistent cache: failed to write \(url.lastPathComponent): \(error)")
            try? FileManager.default.removeItem(at: tmp)
        }
    }

    private func url(for key: String) -> URL {
        baseDirectory.appendingPathComponent("\(key).mesh", isDirectory: false)
    }
}

internal enum DiskCacheKey {
    /// Computes a stable disk key for a node tree.
    /// Uses JSON-with-sorted-keys to match Cadova's `GeometryNode` Codable form deterministically.
    static func compute<D: Dimensionality>(for node: D.Node) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(node)
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
