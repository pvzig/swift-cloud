import CloudSDK
import Foundation
import GoogleCloudStorage

/// Binds object operations to a bucket without changing streaming, checksum,
/// generation precondition, or retry behavior. The injected client is caller-owned.
public struct BucketClient: Sendable {
    public let binding: BucketBinding
    private let client: any StorageProtocol

    public init(_ binding: BucketBinding, client: any StorageProtocol) {
        self.binding = binding
        self.client = client
    }

    public func read(
        _ object: String,
        options: ReadObjectOptions = .init()
    ) -> any ReadObjectHandleProtocol {
        client.readObject(from: binding.name, object: object, options: options)
    }

    public func write(
        _ data: Data,
        as object: String,
        options: WriteObjectOptions = .default
    ) async throws -> GoogleCloudStorage.Object {
        try await client.writeObject(data, to: binding.name, as: object, options: options)
    }

    public func write(
        _ source: some WriteObjectSource,
        as object: String,
        options: WriteObjectOptions = .default
    ) async throws -> GoogleCloudStorage.Object {
        try await client.writeObject(source, to: binding.name, as: object, options: options)
    }

    public func write(
        _ source: some SeekableWriteObjectSource,
        as object: String,
        options: WriteObjectOptions = .default
    ) async throws -> GoogleCloudStorage.Object {
        try await client.writeObject(source, to: binding.name, as: object, options: options)
    }
}
