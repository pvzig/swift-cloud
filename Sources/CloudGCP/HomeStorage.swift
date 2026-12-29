import Foundation
import GoogleCloudStorage
import GoogleGax

/// Owns lazy SDK client creation and reuse. Requests may overlap across actor
/// suspension points; Cloud Storage preconditions enforce write correctness.
actor HomeStorage {
    private let clientOptions: ClientOptions
    private var storageClient: (any StorageProtocol)?
    private var controlClient: (any StorageControlProtocol)?

    init(
        clientOptions: ClientOptions = .init(),
        storageClient: (any StorageProtocol)? = nil,
        controlClient: (any StorageControlProtocol)? = nil
    ) {
        self.clientOptions = clientOptions
        self.storageClient = storageClient
        self.controlClient = controlClient
    }

    func projectOwnsBucket(_ bucket: String, projectID: String) async throws -> Bool {
        try Task.checkCancellation()
        let client = try control()
        var request = ListBucketsRequest().with {
            $0.parent = "projects/\(projectID)"
            $0.prefix = bucket
        }
        repeat {
            let response = try await client.listBuckets(request: request)
            try Task.checkCancellation()
            guard response.unreachable.isEmpty else {
                throw RequestError.malformedResponse("The home bucket ownership listing was incomplete.")
            }
            if response.buckets.contains(where: { $0.name.split(separator: "/").last == Substring(bucket) }) {
                return true
            }
            request.pageToken = response.nextPageToken
        } while !request.pageToken.isEmpty
        return false
    }

    func createBucket(_ bucket: String, projectID: String, location: String) async throws {
        try Task.checkCancellation()
        _ = try await control().createBucket(
            request: .init().with {
                $0.parent = "projects/_"
                $0.bucketId = bucket
                $0.bucket = .init().with {
                    $0.project = "projects/\(projectID)"
                    $0.location = location
                    $0.iamConfig = .init().with {
                        $0.uniformBucketLevelAccess = .init().with { $0.enabled = true }
                        $0.publicAccessPrevention = "enforced"
                    }
                }
            }
        )
        try Task.checkCancellation()
    }

    func write(_ data: Data, bucket: String, object: String, ifAbsent: Bool) async throws {
        try Task.checkCancellation()
        let options = WriteObjectOptions().with {
            $0.metadata = .init().with { $0.contentType = "application/json" }
            if ifAbsent {
                $0.preconditions = .init().with { $0.ifGenerationMatch = 0 }
            }
        }
        _ = try await dataClient().writeObject(data, to: bucket, as: object, options: options)
        try Task.checkCancellation()
    }

    func read(bucket: String, object: String) async throws -> Data {
        try Task.checkCancellation()
        let download = try dataClient().readObject(from: bucket, object: object)
        defer { download.cancel() }
        return try await withTaskCancellationHandler {
            do {
                // A not-found while resuming a body must remain a read failure.
                // Only initial metadata can establish that an item is absent.
                _ = try await download.metadata
            } catch {
                try Self.propagateCancellation(error)
                switch error {
                case ReadObjectError.requestError(.service(let serviceError)) where serviceError.code == .notFound:
                    throw GCP.Home.Error.itemNotFound(bucket: bucket, object: object)
                case ReadObjectError.requestError(.http(let details)) where details.httpStatusCode == 404:
                    // GCS media downloads can return an unstructured 404. A proxy
                    // can do the same, so confirm absence through the metadata RPC
                    // before allowing a new passphrase or an empty stack.
                    try await confirmMissingObject(bucket: bucket, object: object)
                default:
                    break
                }
                throw error
            }
            var data = Data()
            for try await chunk in download.body {
                try Task.checkCancellation()
                data.append(chunk.data)
            }
            // Exhaust the body so checksum and resume failures occur before JSON
            // decoding or any decision to initialize remote state.
            try Task.checkCancellation()
            return data
        } onCancel: {
            download.cancel()
        }
    }

    private func confirmMissingObject(bucket: String, object: String) async throws {
        do {
            _ = try await control().getObject(
                request: .init().with {
                    $0.bucket = "projects/_/buckets/\(bucket)"
                    $0.object = object
                }
            )
            try Task.checkCancellation()
        } catch {
            try Self.propagateCancellation(error)
            if case RequestError.service(let serviceError) = error, serviceError.code == .notFound {
                throw GCP.Home.Error.itemNotFound(bucket: bucket, object: object)
            }
            throw error
        }
    }

    private func dataClient() throws -> any StorageProtocol {
        if let storageClient { return storageClient }
        let client = try StorageClient(.init(client: clientOptions))
        storageClient = client
        return client
    }

    private func control() throws -> any StorageControlProtocol {
        if let controlClient { return controlClient }
        let client = try StorageControlClient(clientOptions)
        controlClient = client
        return client
    }

    /// SDK wrappers can retain cancellation even when the current Swift task
    /// was not cancelled. Recovery must never turn that status into success.
    nonisolated static func propagateCancellation(_ error: any Error) throws {
        if Task.isCancelled || isCancellation(error) {
            throw CancellationError()
        }
    }

    private nonisolated static func isCancellation(_ error: any Error) -> Bool {
        switch error {
        case is CancellationError:
            true
        case let error as ServiceError:
            error.code == .cancelled
        case let error as URLError:
            error.code == .cancelled
        case RequestError.service(let error):
            isCancellation(error)
        case RequestError.io(let error), WriteObjectError.sourceError(let error):
            isCancellation(error)
        case RequestError.http(let details):
            details.httpStatusCode == 499
        case RequestError.exhausted(let error):
            error.source.map(isCancellation) ?? false
        case ReadObjectError.requestError(let error), WriteObjectError.requestError(let error):
            isCancellation(error)
        case ReadObjectError.resumeFailed(_, let error):
            isCancellation(error)
        case ReadObjectError.unexpectedServerResponse(let status, _),
            WriteObjectError.unexpectedServerResponse(let status, _):
            status == 499
        default:
            false
        }
    }
}
