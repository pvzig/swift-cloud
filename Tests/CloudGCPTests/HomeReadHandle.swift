import Foundation
import GoogleCloudStorage
import Synchronization

/// A deferred download with a separately fallible initial response and body.
final class HomeReadHandle: ReadObjectHandleProtocol, Sendable {
    private let data: Data
    private let metadataError: (any Error)?
    private let bodyError: (any Error)?
    private let onMetadata: @Sendable () async throws -> Void
    private let position = Mutex(0)
    private let cancellation = Mutex(false)

    init(
        data: Data,
        metadataError: (any Error)? = nil,
        bodyError: (any Error)? = nil,
        onMetadata: @escaping @Sendable () async throws -> Void = {}
    ) {
        self.data = data
        self.metadataError = metadataError
        self.bodyError = bodyError
        self.onMetadata = onMetadata
    }

    var metadata: ReadObjectMetadata {
        get async throws {
            try await onMetadata()
            if let metadataError { throw metadataError }
            return .init()
        }
    }

    var body: any AsyncSequence<ByteChunk, any Error> & Sendable {
        AsyncThrowingStream(unfolding: {
            let step = self.position.withLock { value in
                defer { value += 1 }
                return value
            }
            if step == 0 { return ByteChunk(self.data) }
            if let bodyError = self.bodyError { throw bodyError }
            return nil
        })
    }

    var cancelled: Bool { cancellation.withLock { $0 } }

    func cancel() {
        cancellation.withLock { $0 = true }
    }
}
