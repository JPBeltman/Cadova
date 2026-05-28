import Foundation
import Testing
@testable import Cadova

struct MeshBlobCoderTests {
    private static let sampleBlob = MeshBlob3D(parts: [
        MeshBlob3D.Part(
            vertices: [0, 0, 0,  1, 0, 0,  0, 1, 0],
            triangles: [0, 1, 2]
        ),
        MeshBlob3D.Part(
            vertices: [0.5, 0.5, 0.5,  1.5, 0.5, 0.5,  0.5, 1.5, 0.5],
            triangles: [0, 1, 2]
        )
    ])

    @Test func `encode and decode round-trips vertex and triangle data`() throws {
        let data = MeshBlobCoder.encode(Self.sampleBlob)
        let decoded = try MeshBlobCoder.decode(data)

        #expect(decoded.parts.count == Self.sampleBlob.parts.count)
        for (got, expected) in zip(decoded.parts, Self.sampleBlob.parts) {
            #expect(got.vertices == expected.vertices)
            #expect(got.triangles == expected.triangles)
        }
    }

    @Test func `encode and decode round-trips empty blob`() throws {
        let empty = MeshBlob3D(parts: [])
        let decoded = try MeshBlobCoder.decode(MeshBlobCoder.encode(empty))
        #expect(decoded.parts.isEmpty)
    }

    @Test func `decode rejects wrong magic bytes`() throws {
        var data = MeshBlobCoder.encode(Self.sampleBlob)
        data[0] = 0xFF
        #expect(throws: PersistentCacheError.invalidFormat) {
            try MeshBlobCoder.decode(data)
        }
    }

    @Test func `decode rejects truncated data`() {
        // 3 bytes: too short to even contain the magic
        let data = Data([0x43, 0x44, 0x56])
        #expect(throws: PersistentCacheError.truncatedData) {
            try MeshBlobCoder.decode(data)
        }
    }

    @Test func `decode rejects unsupported version`() throws {
        var data = MeshBlobCoder.encode(Self.sampleBlob)
        // Version is a little-endian UInt32 at byte offset 4. Current version is 2 ([2, 0, 0, 0]).
        // Writing 99 in the low byte gives version == 99.
        data[4] = 99
        #expect(throws: PersistentCacheError.unsupportedVersion(99)) {
            try MeshBlobCoder.decode(data)
        }
    }
}

struct DiskCacheIntegrationTests {
    private func tempDir() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    @Test func `disk cache persists result across evaluation contexts`() async throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let cache = PersistentCache(directory: dir)
        let geometry = Box(4).adding { Sphere(diameter: 3) }

        // First context: fresh evaluation writes the union blob to disk.
        let ctx1 = EvaluationContext(persistentCache: cache)
        let br1 = try await ctx1.buildResult(for: geometry.withDraftSegmentation(), in: .defaultEnvironment)
        _ = try await ctx1.result(for: br1.node)
        let freshCount = await ctx1.cache3D.count

        // Second context, same cache directory: the union node should be a disk hit,
        // meaning Box and Sphere are never evaluated — only one entry enters the in-memory cache.
        let ctx2 = EvaluationContext(persistentCache: cache)
        let br2 = try await ctx2.buildResult(for: geometry.withDraftSegmentation(), in: .defaultEnvironment)
        _ = try await ctx2.result(for: br2.node)
        let cacheHitCount = await ctx2.cache3D.count

        // Fresh context evaluates box + sphere + union = 3 entries.
        // Cache-hit context skips re-evaluation of children = 1 entry.
        #expect(freshCount > cacheHitCount)
        #expect(cacheHitCount == 1)
    }

    @Test func `blobs exceeding maxBlobBytes are not persisted`() async throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        // 1-byte limit means no blob can ever be written.
        let cache = PersistentCache(directory: dir, maxBlobBytes: 1)
        let geometry = Box(4).adding { Sphere(diameter: 3) }

        let ctx1 = EvaluationContext(persistentCache: cache)
        let br1 = try await ctx1.buildResult(for: geometry.withDraftSegmentation(), in: .defaultEnvironment)
        _ = try await ctx1.result(for: br1.node)

        // Second context: disk write was skipped, so all nodes must be recomputed.
        let ctx2 = EvaluationContext(persistentCache: cache)
        let br2 = try await ctx2.buildResult(for: geometry.withDraftSegmentation(), in: .defaultEnvironment)
        _ = try await ctx2.result(for: br2.node)
        let count = await ctx2.cache3D.count

        // Without a disk hit the full subtree is evaluated (box, sphere, union = 3).
        #expect(count > 1)
    }
}
