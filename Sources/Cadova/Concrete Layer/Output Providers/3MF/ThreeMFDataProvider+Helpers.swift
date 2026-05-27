import Foundation
import Manifold3D
internal import ThreeMF
internal import Zip
internal import Nodal

struct TriangleOIDMapping {
    private typealias Entry = (range: Range<Int>, originalID: Manifold.OriginalID)
    private let sortedEntries: [Entry]

    init(indexSets: [Manifold.OriginalID: IndexSet]) {
        var entries: [Entry] = []
        for (originalID, indexSet) in indexSets {
            for range in indexSet.rangeView {
                entries.append((range, originalID))
            }
        }
        entries.sort(by: { $0.range.lowerBound < $1.range.lowerBound })
        self.sortedEntries = entries
    }

    /// Looks up the original ID for a triangle index via binary search on
    /// `sortedEntries`. For sequential 0..N iteration prefer ``Cursor``,
    /// which amortizes to O(1) per lookup.
    func originalID(for triangleIndex: Int) -> Manifold.OriginalID? {
        var low = 0
        var high = sortedEntries.count - 1
        while low <= high {
            let mid = (low + high) / 2
            let entry = sortedEntries[mid]
            if triangleIndex < entry.range.lowerBound {
                high = mid - 1
            } else if triangleIndex >= entry.range.upperBound {
                low = mid + 1
            } else {
                return entry.originalID
            }
        }
        return nil
    }

    /// Forward-only cursor for iterating triangles in ascending index order.
    /// Each lookup is amortized O(1) — the cursor only advances.
    struct Cursor {
        private let entries: [Entry]
        private var index: Int = 0

        init(mapping: TriangleOIDMapping) {
            self.entries = mapping.sortedEntries
        }

        mutating func originalID(for triangleIndex: Int) -> Manifold.OriginalID? {
            while index < entries.count, entries[index].range.upperBound <= triangleIndex {
                index += 1
            }
            guard index < entries.count else { return nil }
            let entry = entries[index]
            return entry.range.contains(triangleIndex) ? entry.originalID : nil
        }
    }

    func cursor() -> Cursor { Cursor(mapping: self) }
}

extension Metadata {
    var threeMFMetadata: [ThreeMF.Metadata] {
        [
            title.map { .init(name: .title, value: $0) },
            description.map { .init(name: .description, value: $0) },
            author.map { .init(name: .designer, value: $0) },
            license.map { .init(name: .licenseTerms, value: $0) },
            date.map { .init(name: .creationDate, value: $0) },
            application.map { .init(name: .application, value: $0) }
        ].compactMap { $0 }
    }
}

extension ModelOptions.Compression {
    var zipCompression: Zip.CompressionLevel {
        switch self {
        case .standard: return .default
        case .fastest: return .fastest
        case .smallest: return .best
        }
    }
}

fileprivate extension ExpandedName {
    static let semantic = CadovaNamespace.semantic
    // Prusa (?) extension
    static let printable = ExpandedName(namespaceName: nil, localName: "printable")
}

struct CadovaNamespace {
    static let uri = "https://cadova.org/3mf"
    fileprivate static let semantic = ExpandedName(namespaceName: uri, localName: "semantic")
}

fileprivate extension PartSemantic {
    init?(xmlAttributeValue value: String) {
        self.init(rawValue: value)
    }

    var xmlAttributeValue: String { rawValue }
}

extension ThreeMF.Item {
    var printable: Bool? {
        get {
            guard let value = customAttributes[.printable] else { return nil }
            switch value {
            case "true", "1": return true
            case "false", "0": return false
            default: return nil
            }
        }
        set {
            customAttributes[.printable] = newValue.map { $0 ? "1" : "0" }
        }
    }

    var semantic: PartSemantic? {
        get {
            customAttributes[.semantic].flatMap(PartSemantic.init(xmlAttributeValue:))
        }
        set {
            customAttributes[.semantic] = newValue?.xmlAttributeValue
        }
    }
}

extension GeometryNode<D3> {
    func deconstructTransform() -> (Self, Transform3D?) {
        if case .transform (let node, let transform) = contents {
            (node, transform)
        } else {
            (self, nil)
        }
    }
}

extension Transform3D {
    var matrix3D: Matrix3D {
        Matrix3D(values: (0..<4).map { column in
            (0..<3).map { row in
                self[row, column]
            }
        })
    }
}
