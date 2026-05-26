import Foundation
import Manifold3D

public struct EvaluationContext: Sendable {
    internal let cache2D = GeometryCache<D2>()
    internal let cache3D = GeometryCache<D3>()

    internal init() {}

    // Phase 1 instrumentation — remove before merging upstream.
    public func dumpCacheStats() async {
        let h2 = await cache2D.hits, m2 = await cache2D.misses, t2 = await cache2D.evalTimeSeconds, c2 = await cache2D.count
        let h3 = await cache3D.hits, m3 = await cache3D.misses, t3 = await cache3D.evalTimeSeconds, c3 = await cache3D.count
        print("--- Cadova cache stats ---")
        print(String(format: "  2D: hits=%d misses=%d entries=%d evalTime=%.3fs", h2, m2, c2, t2))
        print(String(format: "  3D: hits=%d misses=%d entries=%d evalTime=%.3fs", h3, m3, c3, t3))
        let totalHits = h2 + h3, totalMisses = m2 + m3, totalTime = t2 + t3
        let hitRate = (totalHits + totalMisses) == 0 ? 0 : 100.0 * Double(totalHits) / Double(totalHits + totalMisses)
        print(String(format: "  total: hits=%d misses=%d hit-rate=%.1f%% evalTime=%.3fs",
                     totalHits, totalMisses, hitRate, totalTime))
        print("--------------------------")
    }
}

internal extension EvaluationContext {
    private func cache<D: Dimensionality>() -> GeometryCache<D> {
        switch D.self {
        case is D2.Type: cache2D as! GeometryCache<D>
        case is D3.Type: cache3D as! GeometryCache<D>
        default: fatalError()
        }
    }

    func result<D: Dimensionality>(for node: D.Node) async throws -> EvaluationResult<D> {
        try await cache().result(for: node, in: self)
    }

    func results<D: Dimensionality>(for nodes: [D.Node]) async throws -> [EvaluationResult<D>] {
        try await nodes.asyncMap { try await self.result(for: $0) }
    }
}

internal extension EvaluationContext {
    func buildResult<D: Dimensionality>(for geometry: D.Geometry, in environment: EnvironmentValues) async throws -> D.BuildResult {
        try await environment.whileCurrent {
            try await geometry.build(in: environment, context: self)
        }
    }

    func buildResults<D: Dimensionality>(for geometries: [D.Geometry], in environment: EnvironmentValues) async throws -> [D.BuildResult] {
        try await geometries.asyncMap {
            try await buildResult(for: $0, in: environment)
        }
    }

    func result<D: Dimensionality>(for geometry: D.Geometry, in environment: EnvironmentValues) async throws -> EvaluationResult<D> {
        let buildResult = try await buildResult(for: geometry, in: environment)
        return try await result(for: buildResult.node)
    }

    /// Builds geometry as a top-level model, resolving `only()` modifiers.
    ///
    /// Use this method when building geometry for final output (e.g., in Model or for testing).
    /// Unlike `buildResult`, this method:
    /// - Resolves any `only()` modifier, returning the isolated geometry if present
    ///
    func buildModelResult<D: Dimensionality>(for geometry: D.Geometry, in environment: EnvironmentValues) async throws -> D.BuildResult {
        try await buildResult(for: geometry, in: environment).resolvingOnly
    }
}

internal extension EvaluationContext {
    // MARK: - Materialized results

    func materializedResult<D: Dimensionality, Key: CacheKey>(
        key: Key,
        generator: @escaping @Sendable () async throws -> D.Node.Result
    ) async throws -> D.BuildResult {
        let materializedNode = D.Node.materialized(cacheKey: OpaqueKey(key))
        try await cache().declareGenerator(for: materializedNode, generator: generator)
        return D.BuildResult(materializedNode)
    }

    func materializedResult<D: Dimensionality, Input: Dimensionality, Key: CacheKey>(
        buildResult: Input.BuildResult,
        key: Key,
        generator: @escaping @Sendable () async throws -> D.Node.Result
    ) async throws -> D.BuildResult {
        return try await materializedResult(key: key, generator: generator)
            .replacing(elements: buildResult.elements)
    }
}
