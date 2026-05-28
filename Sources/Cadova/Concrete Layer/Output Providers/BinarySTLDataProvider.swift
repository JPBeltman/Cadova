import Foundation
import Manifold3D

struct BinarySTLDataProvider: OutputDataProvider {
    let result: D3.BuildResult
    let options: ModelOptions
    let fileExtension = "stl"

    func generateOutput(context: EvaluationContext) async throws -> Data {
        let acceptedSemantics = options.includedPartSemantics(for: .stl)
        let solidParts = result.elements[PartCatalog.self].mergedOutputs
            .filter { acceptedSemantics.contains($0.key.semantic) }.map(\.value)

        let allParts = [result] + solidParts
        let union = GeometryNode.boolean(allParts.map(\.node), type: .union)

        let concrete = try await context.result(for: union).concrete
        let meshGL = concrete.meshGL()

        let metadata = options[Metadata.self]
        let name = metadata.title ?? options[ModelName.self].name ?? "Cadova model"
        let description = metadata.description
        let author = metadata.author.map { "Author: " + $0 }
        let header = [name, description, author].compactMap { $0 }.joined(separator: "\n")
        return stlData(for: meshGL, header: header)
    }

    private func stlData(for meshGL: MeshGL, header: String) -> Data {
        let vertices = meshGL.vertices
        let triangles = meshGL.triangles

        // Layout of a binary STL file:
        //   80 byte header
        //    4 byte triangle count (UInt32)
        //  then per triangle:
        //   12 bytes normal  (3 × Float32)
        //   12 bytes vertex A
        //   12 bytes vertex B
        //   12 bytes vertex C
        //    2 bytes attribute count (UInt16)
        let triangleByteSize = MemoryLayout<Float32>.size * 3 * 4 + MemoryLayout<UInt16>.size
        let totalSize = 80 + MemoryLayout<UInt32>.size + triangles.count * triangleByteSize

        // Build into a contiguous `[UInt8]`, then wrap in `Data` once at the end.
        // This avoids ~14 small Data allocations per triangle.
        var bytes = [UInt8](repeating: 0, count: totalSize)

        bytes.withUnsafeMutableBufferPointer { buffer in
            let base = buffer.baseAddress!
            var offset = 0

            // Header (zero-filled, with the textual prefix copied in)
            let nameData = Data(header.utf8.prefix(80)).replacing("\n".utf8, with: [0])
            _ = nameData.copyBytes(to: UnsafeMutableBufferPointer(start: base, count: nameData.count))
            offset += 80

            func writeUInt32(_ value: UInt32) {
                var v = value.littleEndian
                memcpy(base.advanced(by: offset), &v, 4)
                offset += 4
            }

            func writeUInt16(_ value: UInt16) {
                var v = value.littleEndian
                memcpy(base.advanced(by: offset), &v, 2)
                offset += 2
            }

            func writeFloat(_ value: Double) {
                var v = Float32(value).bitPattern.littleEndian
                memcpy(base.advanced(by: offset), &v, 4)
                offset += 4
            }

            func writeVector(_ vector: Vector3D) {
                writeFloat(vector.x)
                writeFloat(vector.y)
                writeFloat(vector.z)
            }

            writeUInt32(UInt32(triangles.count))

            for triangle in triangles {
                let normal = ((vertices[triangle.b] - vertices[triangle.a])
                                × (vertices[triangle.c] - vertices[triangle.a])).normalized
                writeVector(normal)
                writeVector(vertices[triangle.a])
                writeVector(vertices[triangle.b])
                writeVector(vertices[triangle.c])
                writeUInt16(0) // attribute byte count
            }

            assert(offset == totalSize)
        }

        return Data(bytes)
    }
}
