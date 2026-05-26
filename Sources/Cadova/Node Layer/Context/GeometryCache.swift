import Foundation
import Manifold3D

// GeometryCache maintains a mapping between geometry nodes and concrete geometry to avoid repeated evaluation

internal actor GeometryCache<D: Dimensionality> {
    private var entries: [D.Node: Task<D.Node.Result, any Error>] = [:]

    // Phase 1 instrumentation — remove before merging upstream.
    private(set) var hits: Int = 0
    private(set) var misses: Int = 0
    private(set) var evalTimeSeconds: Double = 0

    func result(for node: D.Node, in context: EvaluationContext) async throws -> D.Node.Result {
        guard !node.isEmpty else { return .empty }

        if let existing = entries[node] {
            hits += 1
            return try await existing.value
        }
        misses += 1
        let task = Task { try await node.evaluate(in: context).baked() }
        entries[node] = task
        let start = Date()
        let result = try await task.value
        evalTimeSeconds += Date().timeIntervalSince(start)
        return result
    }

    func declareGenerator(for node: D.Node, generator: @escaping @Sendable () async throws -> D.Node.Result) async throws {
        if entries[node] == nil {
            entries[node] = Task(operation: generator)
        }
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
