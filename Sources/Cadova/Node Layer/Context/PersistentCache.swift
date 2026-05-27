import Foundation

/// A persistent on-disk cache of evaluated 3D geometry, keyed by the structural hash of the
/// node tree that produced it.
///
/// Cadova's evaluation cache lives inside an ``EvaluationContext`` and normally dies with the
/// process. Passing a `PersistentCache` to ``ModelFileGenerator/init(persistentCache:)`` causes
/// evaluated 3D sub-trees to be written to disk after the first run and reloaded on subsequent
/// runs, dramatically speeding up tight iteration loops where most of the geometry is unchanged.
///
/// ### Limitations
/// - Only 3D sub-trees are persisted; 2D evaluation already completes in milliseconds.
/// - Sub-trees whose result carries a material mapping are not persisted. Manifold's
///   `OriginalID` provenance is not currently preserved across the serialization round-trip.
///   In practice this means any geometry that has had a material applied via
///   `applyMaterial(...)` falls back to the in-memory cache only.
/// - Trivial leaf nodes (primitive shapes and transforms) are deliberately not persisted —
///   recomputing them is cheaper than the cache round-trip.
/// - Stored blobs are byte-for-byte the host's in-memory representation and are tagged
///   with an architecture/endianness marker; they cannot be shared between machines.
///
/// ### Eviction
/// On construction, entries beyond `maxBytes` (oldest by file modification date) are
/// evicted in a background task. Reading a cached entry touches its modification date
/// so frequently-used entries stay alive.
///
/// ### Blob size threshold
/// Blobs larger than `maxBlobBytes` are not persisted. Rehydrating a giant mesh runs
/// `Manifold(meshGL:)` over every triangle and approaches the cost of fresh evaluation,
/// so above some threshold the cache stops paying for itself. The default is 64 MiB,
/// which lets typical sub-tree results through but skips multi-million-triangle
/// top-level unions. Pass `.max` to disable the threshold.
///
/// ### Example
/// ```swift
/// let cache = PersistentCache(directory: URL(fileURLWithPath: ".build/cadova-cache"))
/// let generator = ModelFileGenerator(persistentCache: cache)
/// let file = try await generator.build(named: "thing") { Box(x: 10, y: 10, z: 10) }
/// _ = try await file.data()
/// ```
public struct PersistentCache: Sendable {
    public let directory: URL
    public let maxBytes: Int
    public let maxBlobBytes: Int

    public init(
        directory: URL,
        maxBytes: Int = 1_000_000_000,
        maxBlobBytes: Int = 64 * 1024 * 1024
    ) {
        self.directory = directory
        self.maxBytes = maxBytes
        self.maxBlobBytes = maxBlobBytes
    }
}
