import Foundation
import GoogleCloudStorage
import GoogleGax
import Synchronization

/// Records SDK requests without networking. Synchronous read-handle creation and
/// asynchronous writes share the same mutex-protected in-memory object store.
final class HomeStorageRecorder: StorageProtocol, StorageControlProtocol, Sendable {
    private struct State: Sendable {
        var bucketOwned = false
        var objects: [String: Data] = [:]
        var lists: [ListBucketsRequest] = []
        var creates: [CreateBucketRequest] = []
        var metadataRequests: [GetObjectRequest] = []
        var writes: [(bucket: String, object: String, data: Data, options: WriteObjectOptions)] = []
        var reads: [HomeReadHandle] = []
    }

    private let state: Mutex<State>
    private let createConflict: Bool
    private let squatted: Bool
    private let createError: (any Error)?
    private let writeError: (any Error)?
    private let metadataError: (any Error)?
    private let confirmationError: (any Error)?
    private let bodyError: (any Error)?
    private let racingObject: Data?
    private let paginate: Bool
    private let onMetadata: @Sendable () async throws -> Void

    init(
        bucketOwned: Bool = false,
        objects: [String: Data] = [:],
        createConflict: Bool = false,
        squatted: Bool = false,
        createError: (any Error)? = nil,
        writeError: (any Error)? = nil,
        metadataError: (any Error)? = nil,
        confirmationError: (any Error)? = nil,
        bodyError: (any Error)? = nil,
        racingObject: Data? = nil,
        paginate: Bool = false,
        onMetadata: @escaping @Sendable () async throws -> Void = {}
    ) {
        state = Mutex(State(bucketOwned: bucketOwned, objects: objects))
        self.createConflict = createConflict
        self.squatted = squatted
        self.createError = createError
        self.writeError = writeError
        self.metadataError = metadataError
        self.confirmationError = confirmationError
        self.bodyError = bodyError
        self.racingObject = racingObject
        self.paginate = paginate
        self.onMetadata = onMetadata
    }

    var lists: [ListBucketsRequest] { state.withLock { $0.lists } }
    var creates: [CreateBucketRequest] { state.withLock { $0.creates } }
    var metadataRequests: [GetObjectRequest] { state.withLock { $0.metadataRequests } }
    var writes: [(bucket: String, object: String, data: Data, options: WriteObjectOptions)] {
        state.withLock { $0.writes }
    }
    var reads: [HomeReadHandle] { state.withLock { $0.reads } }

    func object(_ name: String) -> Data? { state.withLock { $0.objects[name] } }

    func listBuckets(request: ListBucketsRequest, options: RequestOptions) async throws -> ListBucketsResponse {
        state.withLock { state in
            state.lists.append(request)
            if paginate && request.pageToken.isEmpty {
                return .init().with {
                    $0.buckets = [.init().with { $0.name = "projects/_/buckets/\(request.prefix)-other" }]
                    $0.nextPageToken = "next"
                }
            }
            return .init().with {
                if state.bucketOwned {
                    $0.buckets = [.init().with { $0.name = "projects/_/buckets/\(request.prefix)" }]
                }
            }
        }
    }

    func createBucket(request: CreateBucketRequest, options: RequestOptions) async throws -> Bucket {
        try state.withLock { state in
            state.creates.append(request)
            if let createError { throw createError }
            if squatted { throw RequestError.service(.init(code: .alreadyExists, message: "Name unavailable")) }
            state.bucketOwned = true
            if createConflict { throw RequestError.service(.init(code: .alreadyExists, message: "Concurrent winner")) }
            return request.bucket ?? .init()
        }
    }

    func getObject(request: GetObjectRequest, options: RequestOptions) async throws -> GoogleCloudStorage.Object {
        state.withLock { $0.metadataRequests.append(request) }
        if let confirmationError { throw confirmationError }
        return .init().with { $0.name = request.object }
    }

    func writeObject(
        _ source: some WriteObjectSource,
        to bucket: String,
        as objectName: String,
        options: WriteObjectOptions
    ) async throws -> GoogleCloudStorage.Object {
        var source = source
        var data = Data()
        while let chunk = try await source.read(maxBytes: 1024) {
            data.append(chunk.data)
        }
        let payload = data
        return try state.withLock { state in
            state.writes.append((bucket, objectName, payload, options))
            if let writeError { throw writeError }
            if let racingObject, state.objects[objectName] == nil {
                state.objects[objectName] = racingObject
            }
            if options.preconditions?.ifGenerationMatch == 0 && state.objects[objectName] != nil {
                throw RequestError.service(.init(code: .failedPrecondition, message: "Generation mismatch"))
            }
            state.objects[objectName] = payload
            return .init()
        }
    }

    func readObject(from bucket: String, object: String, options: ReadObjectOptions) -> any ReadObjectHandleProtocol {
        state.withLock { state in
            let data = state.objects[object]
            let missing = ReadObjectError.requestError(.service(.init(code: .notFound, message: "Missing object")))
            let handle = HomeReadHandle(
                data: data ?? Data(),
                metadataError: metadataError ?? (data == nil ? missing : nil),
                bodyError: bodyError,
                onMetadata: onMetadata
            )
            state.reads.append(handle)
            return handle
        }
    }
}
