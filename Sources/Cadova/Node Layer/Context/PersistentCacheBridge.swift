import Foundation
import Manifold3D

/// Bridges between Cadova's evaluation results and the on-disk mesh blob format.
///
/// Only 3D results are persisted, and only when they carry no material mapping —
/// see ``PersistentCache`` for the rationale and limitations.
internal enum PersistentCacheBridge {
    /// Convert an `EvaluationResult<D3>` into a serializable blob, or `nil` if the result
    /// is ineligible (contains material provenance that wouldn't survive the round-trip).
    static func blob(from result: EvaluationResult<D3>) -> MeshBlob3D? {
        guard result.isEligibleForPersistentCache else { return nil }
        let parts: [MeshBlob3D.Part] = result.parts.map { manifold in
            let mesh = manifold.meshGL()
            var vertices: [Double] = []
            vertices.reserveCapacity(mesh.vertexCount * 3)
            for v in mesh.vertices {
                vertices.append(v.x)
                vertices.append(v.y)
                vertices.append(v.z)
            }
            var triangles: [UInt32] = []
            triangles.reserveCapacity(mesh.triangleCount * 3)
            for t in mesh.triangles {
                triangles.append(UInt32(t.a))
                triangles.append(UInt32(t.b))
                triangles.append(UInt32(t.c))
            }
            return MeshBlob3D.Part(vertices: vertices, triangles: triangles)
        }
        return MeshBlob3D(parts: parts)
    }

    /// Rebuild an `EvaluationResult<D3>` from a cached blob. Returns nil on any reconstruction
    /// failure; callers fall back to fresh evaluation.
    static func hydrate(blob: MeshBlob3D) -> EvaluationResult<D3>? {
        do {
            let manifolds: [Manifold] = try blob.parts.map { part in
                var vertices: [Vector3D] = []
                vertices.reserveCapacity(part.vertices.count / 3)
                var i = 0
                while i + 2 < part.vertices.count {
                    vertices.append(Vector3D(x: part.vertices[i], y: part.vertices[i + 1], z: part.vertices[i + 2]))
                    i += 3
                }
                var triangles: [Manifold3D.Triangle] = []
                triangles.reserveCapacity(part.triangles.count / 3)
                var j = 0
                while j + 2 < part.triangles.count {
                    let a = Int(part.triangles[j])
                    let b = Int(part.triangles[j + 1])
                    let c = Int(part.triangles[j + 2])
                    triangles.append(Manifold3D.Triangle(a, b, c))
                    j += 3
                }
                let meshGL = MeshGL(vertices: vertices, triangles: triangles)
                return try Manifold(meshGL)
            }
            return try EvaluationResult<D3>(cachedParts: manifolds)
        } catch {
            return nil
        }
    }
}
