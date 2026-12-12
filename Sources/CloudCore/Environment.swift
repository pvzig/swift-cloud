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

    private struct NameValuePair: Codable {
        let name: String
        let value: String
    }

    private struct KeyValuePair: Codable {
        let key: String
        let value: String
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
        context.store.track(self)
        if let initial {
            self.merge(initial)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        let values = self.values
        switch shape {
        case .keyValue:
            try container.encode(values.reduce(into: [:]) { $0[$1.key] = "\($1.value)" })
        case .keyValueList:
            let pairs = values.map { KeyValuePair(key: $0.key, value: "\($0.value)") }
            try container.encode(pairs)
        case .nameValueList:
            let pairs = values.map { NameValuePair(name: $0.key, value: "\($0.value)") }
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
