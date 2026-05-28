import Foundation

/// A cache for evaluated 3D geometry, shared across ``Model``, ``Project``, and ``ModelFileGenerator``.
///
/// `ModelCache` holds the in-memory geometry caches that Cadova uses internally during evaluation.
/// Creating a single instance and passing it to multiple APIs lets them share evaluated sub-trees,
/// avoiding redundant computation when the same geometry appears in multiple models.
///
/// ```swift
/// let cache = ModelCache()
///
/// await Model("part-a", cache: cache) { ... }
/// await Model("part-b", cache: cache) { ... }  // reuses any shared sub-trees from part-a
/// ```
///
/// For persistence across process runs, initialize with a ``PersistentCache``:
///
/// ```swift
/// let cache = ModelCache(persistent: PersistentCache(directory: URL(fileURLWithPath: ".build/cache")))
/// let generator = ModelFileGenerator(cache: cache)
/// ```
///
/// ### Cache lifetime
/// The cache is in-memory by default and is released when the last owner is deallocated.
/// With a ``PersistentCache``, evaluated 3D geometry is also written to disk and reloaded on
/// subsequent runs. See ``PersistentCache`` for limitations and eviction policy.
///
/// ### Models inside a Project
/// When a ``Model`` is used inside a ``Project``, the project's context takes precedence.
/// Pass the cache to ``Project`` instead of individual models to share it across all models
/// in the project.
public struct ModelCache: Sendable {
    internal let context: EvaluationContext

    /// Creates an in-memory cache.
    public init() {
        self.context = EvaluationContext()
    }

    /// Creates an in-memory cache backed by on-disk persistence across runs.
    public init(persistent: PersistentCache) {
        self.context = EvaluationContext(persistentCache: persistent)
    }
}
