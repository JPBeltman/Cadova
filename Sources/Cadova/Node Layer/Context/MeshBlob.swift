import Foundation

internal enum PersistentCacheError: Error, Equatable {
    case invalidFormat
    case unsupportedVersion(UInt32)
    case truncatedData
    case incompatibleArchitecture(found: UInt8, expected: UInt8)
}

internal struct MeshBlob3D: Sendable {
    var parts: [Part]

    struct Part: Sendable {
        var vertices: [Double]
        var triangles: [UInt32]
    }
}

internal enum MeshBlobCoder {
    private static let magic: [UInt8] = [0x43, 0x44, 0x56, 0x43]
    private static let version: UInt32 = 2
    // Architecture/endianness tag — the blob format is byte-for-byte the host's
    // in-memory representation of `Double` and `UInt32`, so a cache cannot be
    // shared across machines with different endianness or float layout.
    private static let architectureTag: UInt8 = {
        #if arch(arm64) && _endian(little)
        return 0x01
        #elseif arch(x86_64) && _endian(little)
        return 0x02
        #else
        return 0xFF
        #endif
    }()

    static func encode(_ blob: MeshBlob3D) -> Data {
        var data = Data()
        data.reserveCapacity(estimatedSize(of: blob))
        data.append(contentsOf: magic)
        data.append(uint32: version)
        data.append(architectureTag) // Data already supports appending a UInt8
        data.append(uint32: UInt32(blob.parts.count))
        for part in blob.parts {
            data.append(uint32: UInt32(part.vertices.count))
            data.append(uint32: UInt32(part.triangles.count))
            part.vertices.withUnsafeBufferPointer { buf in
                data.append(UnsafeBufferPointer(start: buf.baseAddress, count: buf.count))
            }
            part.triangles.withUnsafeBufferPointer { buf in
                data.append(UnsafeBufferPointer(start: buf.baseAddress, count: buf.count))
            }
        }
        return data
    }

    static func decode(_ data: Data) throws -> MeshBlob3D {
        var cursor = Cursor(data: data)
        let prefix = try cursor.readBytes(4)
        guard prefix == magic else { throw PersistentCacheError.invalidFormat }
        let version = try cursor.readUInt32()
        guard version == Self.version else { throw PersistentCacheError.unsupportedVersion(version) }
        let arch = try cursor.readByte()
        guard arch == architectureTag else {
            throw PersistentCacheError.incompatibleArchitecture(found: arch, expected: architectureTag)
        }

        let partCount = Int(try cursor.readUInt32())
        var parts: [MeshBlob3D.Part] = []
        parts.reserveCapacity(partCount)
        for _ in 0..<partCount {
            let vertexCount = Int(try cursor.readUInt32())
            let triangleCount = Int(try cursor.readUInt32())
            let vertices: [Double] = try cursor.readUnalignedArray(count: vertexCount)
            let triangles: [UInt32] = try cursor.readUnalignedArray(count: triangleCount)
            parts.append(.init(vertices: vertices, triangles: triangles))
        }
        return MeshBlob3D(parts: parts)
    }

    private static func estimatedSize(of blob: MeshBlob3D) -> Int {
        var size = 4 /* magic */ + 4 /* version */ + 1 /* arch */ + 4 /* partCount */
        for part in blob.parts {
            size += 8
            size += part.vertices.count * MemoryLayout<Double>.size
            size += part.triangles.count * MemoryLayout<UInt32>.size
        }
        return size
    }
}

private struct Cursor {
    let data: Data
    var offset: Int = 0

    mutating func readBytes(_ count: Int) throws -> [UInt8] {
        guard offset + count <= data.count else { throw PersistentCacheError.truncatedData }
        defer { offset += count }
        return Array(data[data.startIndex + offset ..< data.startIndex + offset + count])
    }

    mutating func readByte() throws -> UInt8 {
        guard offset + 1 <= data.count else { throw PersistentCacheError.truncatedData }
        defer { offset += 1 }
        return data[data.startIndex + offset]
    }

    mutating func readUInt32() throws -> UInt32 {
        guard offset + 4 <= data.count else { throw PersistentCacheError.truncatedData }
        defer { offset += 4 }
        return data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }
    }

    /// Reads a count-prefixed array of trivially-copyable `T` values using
    /// `loadUnaligned`. Avoids `bindMemory`, which has strict aliasing rules
    /// when the underlying storage was originally written as bytes.
    mutating func readUnalignedArray<T>(count: Int) throws -> [T] {
        let stride = MemoryLayout<T>.size
        let bytes = count * stride
        guard offset + bytes <= data.count else { throw PersistentCacheError.truncatedData }
        let startOffset = offset
        offset += bytes
        return data.withUnsafeBytes { raw -> [T] in
            Array<T>(unsafeUninitializedCapacity: count) { buffer, initializedCount in
                for i in 0..<count {
                    buffer[i] = raw.loadUnaligned(fromByteOffset: startOffset + i * stride, as: T.self)
                }
                initializedCount = count
            }
        }
    }
}

private extension Data {
    mutating func append(uint32 value: UInt32) {
        var v = value
        Swift.withUnsafeBytes(of: &v) { self.append(contentsOf: $0) }
    }
}
