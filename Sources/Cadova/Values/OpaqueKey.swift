import Foundation

internal struct OpaqueKey: Hashable, Sendable, Codable, CustomDebugStringConvertible {
    private let content: any Hashable & Sendable & Codable

    internal init<T: Hashable & Sendable & Codable>(_ item: T) {
        content = item
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(content)
    }

    static func == (left: Self, right: Self) -> Bool {
        // `AnyHashable` boxes a `Hashable` value and uses the underlying
        // type's own `Equatable` for comparison, returning false when the
        // concrete types differ. This is the same semantic relied upon by
        // Swift's standard library (e.g. `Set<AnyHashable>`).
        AnyHashable(left.content) == AnyHashable(right.content)
    }

    var debugDescription: String {
        String(describing: content)
    }
}

extension OpaqueKey {
    private enum CodingKeys: CodingKey {
        case type
        case value
    }

    func encode(to encoder: Encoder) throws {
        // Verify the type can round-trip *before* writing anything, so a failure
        // does not produce a partially-written key that decodes incorrectly.
        guard let mangledType = _mangledTypeName(type(of: content)),
              _typeByName(mangledType) != nil
        else {
            throw EncodingError.invalidValue(content, .init(
                codingPath: encoder.codingPath,
                debugDescription: "Cannot resolve a stable mangled type name for \(type(of: content)). This usually means the type lacks runtime metadata (e.g. stripped in release builds)."
            ))
        }

        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(mangledType, forKey: .type)
        try container.encode(content, forKey: .value)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let typeName = try container.decode(String.self, forKey: .type)

        guard let type = _typeByName(typeName) as? any Decodable.Type else {
            fatalError("Failed to interpret mangled type \(typeName)")
        }
        guard let wrapper = try container.decode(type, forKey: .value) as? any Hashable & Codable else {
            fatalError("Failed to cast wrapped value")
        }
        self.content = (wrapper as Any) as! any CacheKey
    }
}
