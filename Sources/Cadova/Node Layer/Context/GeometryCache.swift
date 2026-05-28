import Foundation
import Manifold3D

// GeometryCache maintains a mapping between geometry nodes and concrete geometry to avoid repeated evaluation

internal actor GeometryCache<D: Dimensionality> {
    private var entries: [D.Node: Task<D.Node.Result, any Error>] = [:]
    // Disk-cache keys are deterministic per node and expensive to compute (full
    // JSON encode + SHA256). Memoize them so each unique node is encoded once
    // per process, not once per cache lookup. nil means "we tried and failed".
    private var diskKeys: [D.Node: String?] = [:]

    func result(for node: D.Node, in context: EvaluationContext) async throws -> D.Node.Result {
        guard !node.isEmpty else { return .empty }

        if let existing = entries[node] {
            return try await existing.value
        }

        if let cached = await tryReadDisk(node: node, context: context) {
            entries[node] = Task { cached }
            return cached
        }

        let task = Task { try await node.evaluate(in: context).baked() }
        entries[node] = task
        let result = try await task.value

        await tryWriteDisk(node: node, result: result, context: context)
        return result
    }

    func declareGenerator(for node: D.Node, generator: @escaping @Sendable () async throws -> D.Node.Result) async throws {
        if entries[node] == nil {
            entries[node] = Task(operation: generator)
        }
    }

    // MARK: - Persistent cache integration (3D only)

    private func diskKey(for node: D.Node) -> String? {
        if let cached = diskKeys[node] {
            return cached
        }
        let key: String?
        do {
            key = try DiskCacheKey.compute(for: node)
        } catch {
            logger.warning("Persistent cache: failed to compute key: \(error). Skipping cache for this subtree.")
            key = nil
        }
        diskKeys[node] = key
        return key
    }

    private func tryReadDisk(node: D.Node, context: EvaluationContext) async -> D.Node.Result? {
        guard D.self is D3.Type, let disk = context.diskCache else { return nil }
        guard node.shouldUseDiskCache else { return nil }
        guard let key = diskKey(for: node) else { return nil }
        guard let blob = await disk.read(key: key) else { return nil }
        guard let result = PersistentCacheBridge.hydrate(blob: blob) else { return nil }
        return (result as Any) as? D.Node.Result
    }

    // TODO: detaching this write would let `result(for:)` return as soon as the in-memory
    // result is ready instead of waiting on disk I/O. Doing so safely requires a flush
    // hook (e.g. on `EvaluationContext`) plumbed through `ModelFile.data()` so the cache
    // is durable before the process exits, and so tests can observe the on-disk state.
    private func tryWriteDisk(node: D.Node, result: D.Node.Result, context: EvaluationContext) async {
        guard D.self is D3.Type, let disk = context.diskCache else { return }
        guard node.shouldUseDiskCache else { return }
        guard let blob = PersistentCacheBridge.blob(from: (result as Any) as! EvaluationResult<D3>) else { return }
        guard let key = diskKey(for: node) else { return }
        await disk.write(key: key, blob: blob)
    }
}

internal extension GeometryCache {
    var count: Int {
        entries.count
    }

    func debugPrint() {
        for key in entries.keys {
            print(key.debugDescription)
        }
    }
}
