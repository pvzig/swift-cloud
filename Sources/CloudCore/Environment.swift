import Foundation
import Synchronization

public protocol EnvironmentProvider {
    var environment: Environment { get }
}

public final class Environment: Encodable, Sendable {
    public enum EncodingShape: String, Codable, Sendable {
        case keyValue
        case nameValueList
        case keyValueList
    }

    private let shape: EncodingShape

    private let store = Mutex([String: any Input<String>]())

    /// A point-in-time view of the normalized environment values.
    ///
    /// Components that compose literal and provider-native secret values can
    /// read this at encoding time so links added after initialization are
    /// included in the generated deployment definition.
    public var values: [String: any Input<String>] {
        store.withLock { $0 }
    }

    public init(
        _ initial: [String: any Input<String>]? = nil,
        shape: EncodingShape,
        context: Context = .current
    ) {
        self.shape = shape
        if let initial {
            self.merge(initial)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        let values = self.values
        switch shape {
        case .keyValue:
            try container.encode(values.mapValues(\.description))
        case .keyValueList, .nameValueList:
            let label = shape == .keyValueList ? "key" : "name"
            let pairs = values.sorted { $0.key < $1.key }.map { [label: $0.key, "value": $0.value.description] }
            try container.encode(pairs)
        }
    }

    public subscript(key: String) -> (any Input<String>)? {
        get { store.withLock { $0[Self.key(from: key)] } }
        set { store.withLock { $0[Self.key(from: key)] = newValue } }
    }

    public func merge(_ other: [String: any Input<String>]) {
        // Distinct keys can normalize to one name. Iterate in key order so the
        // winner is the same on every run instead of following hash order.
        let entries = other.sorted { $0.key < $1.key }
        store.withLock { values in
            for (key, value) in entries { values[Self.key(from: key)] = value }
        }
    }
}

extension Environment {
    public static func key(from key: String) -> String {
        tokenize(key, separator: "_").uppercased()
    }
}
