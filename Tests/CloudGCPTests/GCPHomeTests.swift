import Foundation
import GoogleCloudStorage
import GoogleGax
import Testing

@testable import CloudCore
@testable import CloudGCP

@Suite("GCP home state")
struct GCPHomeTests {
    struct Item: HomeProviderItem, Equatable {
        let value: String
    }

    private let bucket = "swift-cloud-assets-example-project"
    private let passphrasePath = "test/testing/passphrase.json"

    private func home(_ recorder: HomeStorageRecorder) -> GCP.Home {
        GCP.Home(projectID: "example-project", location: .usEast1, storageClient: recorder, controlClient: recorder)
    }

    @Test(
        "The live Storage SDK distinguishes a missing object in an existing home",
        .enabled(if: ProcessInfo.processInfo.environment["SWIFT_CLOUD_GCP_TEST_PROJECT"] != nil)
    )
    func liveMissingHomeObject() async throws {
        let project = try #require(ProcessInfo.processInfo.environment["SWIFT_CLOUD_GCP_TEST_PROJECT"])
        let options = ClientOptions().with { $0.quotaProject = project }
        let bucket = "swift-cloud-assets-\(tokenize(project))"
        // Never bootstrap or write. A missing bucket must not make this test pass.
        let owned = try await HomeStorage(clientOptions: options).projectOwnsBucket(bucket, projectID: project)
        try #require(owned, "The project must already have a Swift Cloud home bucket")

        let home = GCP.Home(projectID: project, clientOptions: options)
        let stage = "read-test-\(UUID().uuidString.lowercased())"
        do {
            let _: Item = try await home.getItem(fileName: "missing", with: makeContext(stage: stage))
            Issue.record("A random object unexpectedly exists")
        } catch GCP.Home.Error.itemNotFound(let name, let object) {
            #expect(name == bucket)
            #expect(object == "test/\(stage)/missing.json")
        }
    }

    @Test("Home creates a private project bucket and round-trips existing JSON paths")
    func roundTrip() async throws {
        let recorder = HomeStorageRecorder()
        let home = home(recorder)
        let context = makeContext()
        let expected = Item(value: "persisted")

        try await home.bootstrap(with: context)
        try await home.putItem(expected, fileName: "fixture", with: context)
        let actual: Item = try await home.getItem(fileName: "fixture", with: context)

        #expect(actual == expected)
        let request = try #require(recorder.creates.first)
        #expect(request.parent == "projects/_")
        #expect(request.bucketId == bucket)
        #expect(request.bucket?.project == "projects/example-project")
        #expect(request.bucket?.location == "us-east1")
        #expect(request.bucket?.iamConfig?.uniformBucketLevelAccess?.enabled == true)
        #expect(request.bucket?.iamConfig?.publicAccessPrevention == "enforced")
        let write = try #require(recorder.writes.first)
        #expect(write.bucket == bucket)
        #expect(write.object == "test/testing/fixture.json")
        #expect(write.options.preconditions?.ifGenerationMatch == nil)
        #expect(recorder.reads.allSatisfy { handle in handle.cancelled })
    }

    @Test("Ownership checks exhaust pagination and reject prefix-only matches")
    func paginatedOwnership() async throws {
        let recorder = HomeStorageRecorder(bucketOwned: true, paginate: true)
        try await home(recorder).bootstrap(with: makeContext())
        #expect(recorder.lists.map(\.pageToken) == ["", "next"])
        #expect(recorder.lists.allSatisfy { $0.parent == "projects/example-project" && $0.prefix == bucket })
        #expect(recorder.creates.isEmpty)
    }

    @Test("Home checks project ownership after losing a concurrent bucket-create race")
    func concurrentBootstrap() async throws {
        let recorder = HomeStorageRecorder(createConflict: true)
        try await home(recorder).bootstrap(with: makeContext())
        #expect(recorder.lists.count == 2)
        #expect(recorder.creates.count == 1)
        #expect(recorder.lists.allSatisfy { $0.parent == "projects/example-project" })
    }

    @Test("Home refuses a bucket name owned by another project")
    func squattedBucket() async {
        let recorder = HomeStorageRecorder(squatted: true)
        do {
            try await home(recorder).bootstrap(with: makeContext())
            Issue.record("Expected ownership failure")
        } catch GCP.Home.Error.homeBucketUnavailable(let name, let project, _) {
            #expect(name == bucket)
            #expect(project == "example-project")
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
        #expect(recorder.reads.isEmpty)
        #expect(recorder.writes.isEmpty)
    }

    @Test("A missing passphrase is created once with a generation-zero precondition")
    func missingPassphrase() async throws {
        let recorder = HomeStorageRecorder()
        let home = home(recorder)
        let context = makeContext()
        let first = try await home.passphrase(with: context)
        let second = try await home.passphrase(with: context)
        #expect(first == second)
        #expect(recorder.writes.count == 1)
        let write = try #require(recorder.writes.first)
        #expect(write.object == passphrasePath)
        #expect(write.options.preconditions?.ifGenerationMatch == 0)
        #expect(recorder.reads.allSatisfy { handle in handle.cancelled })
    }

    @Test("A concurrently created passphrase is read back and never overwritten")
    func racingPassphrase() async throws {
        let existing = try JSONEncoder().encode(["password": "existing"])
        let recorder = HomeStorageRecorder(racingObject: existing)
        let passphrase = try await home(recorder).passphrase(with: makeContext())
        #expect(passphrase == "existing")
        #expect(recorder.object(passphrasePath) == existing)
        #expect(recorder.reads.count == 2)
    }

    @Test("A failed passphrase write reports the write failure, not a missing item")
    func passphraseWriteFailure() async {
        let denied = WriteObjectError.requestError(.service(.init(code: .permissionDenied, message: "Forbidden")))
        let recorder = HomeStorageRecorder(writeError: denied)
        await #expect(throws: WriteObjectError.self) {
            _ = try await home(recorder).passphrase(with: makeContext())
        }
        #expect(recorder.object(passphrasePath) == nil)
    }

    @Test("A fresh home can start without an existing stack snapshot")
    func missingState() async throws {
        let recorder = HomeStorageRecorder()
        let home = home(recorder)
        let context = makeContext()
        try await home.bootstrap(with: context)
        try await home.pullState(context: context)
        _ = try await home.passphrase(with: context)
        #expect(recorder.writes.count == 1)
        #expect(recorder.writes.first?.object == passphrasePath)
    }

    @Test("Only structured initial not-found means an item is absent")
    func notFoundClassification() async throws {
        let recorder = HomeStorageRecorder()
        let home = home(recorder)
        do {
            let _: Item = try await home.getItem(fileName: "missing", with: makeContext())
            Issue.record("Expected a missing item")
        } catch {
            #expect(home.isItemNotFoundError(error))
        }
        #expect(!home.isItemNotFoundError(RequestError.service(.init(code: .notFound, message: "Not a home read"))))
        #expect(!home.isItemNotFoundError(ReadObjectError.requestError(.http(.init(httpStatusCode: 404)))))
    }

    @Test("A media download 404 requires a typed metadata confirmation for the same object")
    func missingMediaObject() async throws {
        let recorder = HomeStorageRecorder(
            metadataError: ReadObjectError.requestError(.http(.init(httpStatusCode: 404))),
            confirmationError: RequestError.service(.init(code: .notFound, message: "Missing object"))
        )
        let home = home(recorder)
        let context = makeContext()
        try await home.pullState(context: context)
        _ = try await home.passphrase(with: context)
        #expect(recorder.metadataRequests.map(\.object) == ["test/testing/state.json", passphrasePath])
        #expect(recorder.metadataRequests.allSatisfy { $0.bucket == "projects/_/buckets/\(bucket)" })
        #expect(recorder.writes.count == 1)
        #expect(recorder.writes.first?.options.preconditions?.ifGenerationMatch == 0)
        #expect(recorder.reads.allSatisfy { $0.cancelled })
    }

    @Test("A second HTTP 404 or a failed metadata check cannot establish absence", arguments: 0..<3)
    func failedMediaConfirmation(scenario: Int) async {
        let failure: RequestError =
            switch scenario {
            case 0: .http(.init(httpStatusCode: 404))
            case 1: .service(.init(code: .permissionDenied, message: "Forbidden"))
            default: .service(.init(code: .cancelled, message: "Cancelled"))
            }
        let recorder = HomeStorageRecorder(
            metadataError: ReadObjectError.requestError(.http(.init(httpStatusCode: 404))),
            confirmationError: failure
        )
        let home = home(recorder)
        do {
            _ = try await home.passphrase(with: makeContext())
            Issue.record("Expected metadata check failure")
        } catch {
            #expect(!home.isItemNotFoundError(error))
            #expect((error is CancellationError) == (scenario == 2))
        }
        #expect(recorder.metadataRequests.count == 1)
        #expect(recorder.writes.isEmpty)
    }

    @Test("Authentication, transport and proxy failures cannot initialize state", arguments: 0..<4)
    func initialFailureIsFailClosed(scenario: Int) async {
        let failure: any Error =
            switch scenario {
            case 0: ReadObjectError.requestError(.service(.init(code: .permissionDenied, message: "Forbidden")))
            case 1: ReadObjectError.requestError(.io(URLError(.networkConnectionLost)))
            case 2: ReadObjectError.requestError(.http(.init(httpStatusCode: 404)))
            default:
                ReadObjectError.requestError(.service(.init(code: .unavailable, message: "404 not found in a path")))
            }
        let recorder = HomeStorageRecorder(metadataError: failure)
        let home = home(recorder)
        do {
            _ = try await home.passphrase(with: makeContext())
            Issue.record("Expected initial read failure")
        } catch {
            #expect(!home.isItemNotFoundError(error))
        }
        do {
            try await home.pullState(context: makeContext())
            Issue.record("Expected state read failure")
        } catch {
            #expect(!home.isItemNotFoundError(error))
        }
        #expect(recorder.writes.isEmpty)
        #expect(recorder.metadataRequests.count == (scenario == 2 ? 2 : 0))
        #expect(recorder.reads.allSatisfy { handle in handle.cancelled })
    }

    @Test("Errors after initial metadata never mean absent state", arguments: 0..<3)
    func bodyFailureIsFailClosed(scenario: Int) async throws {
        let existing = try JSONEncoder().encode(["password": "existing"])
        let failure: any Error =
            switch scenario {
            case 0: ReadObjectError.checksumMismatch(expected: "a", actual: "b", algorithm: "CRC32C")
            case 1: ReadObjectError.requestError(.service(.init(code: .notFound, message: "Generation disappeared")))
            default: ReadObjectError.requestError(.http(.init(httpStatusCode: 404)))
            }
        let recorder = HomeStorageRecorder(objects: [passphrasePath: existing], bodyError: failure)
        let home = home(recorder)
        do {
            _ = try await home.passphrase(with: makeContext())
            Issue.record("Expected complete-body validation failure")
        } catch {
            #expect(!home.isItemNotFoundError(error))
        }
        #expect(recorder.metadataRequests.isEmpty)
        #expect(recorder.writes.isEmpty)
        #expect(recorder.reads.allSatisfy { handle in handle.cancelled })
    }

    @Test("Malformed stored JSON is a read failure")
    func invalidJSONIsFailClosed() async {
        let recorder = HomeStorageRecorder(objects: [passphrasePath: Data("not JSON".utf8)])
        await #expect(throws: DecodingError.self) {
            _ = try await home(recorder).passphrase(with: makeContext())
        }
        #expect(recorder.writes.isEmpty)
        #expect(recorder.reads.allSatisfy { handle in handle.cancelled })
    }

    @Test("Cancellation stops creation without race reconciliation", arguments: [false, true], [false, true])
    func cancellationIsNotReconciled(passphrase: Bool, sdkCancellation: Bool) async {
        let createError: any Error =
            sdkCancellation
            ? RequestError.service(.init(code: .cancelled, message: "Cancelled"))
            : CancellationError()
        let writeError: any Error =
            sdkCancellation
            ? WriteObjectError.requestError(.service(.init(code: .cancelled, message: "Cancelled")))
            : CancellationError()
        let recorder = HomeStorageRecorder(createError: createError, writeError: writeError)
        await #expect(throws: CancellationError.self) {
            if passphrase {
                _ = try await home(recorder).passphrase(with: makeContext())
            } else {
                try await home(recorder).bootstrap(with: makeContext())
            }
        }
        #expect(recorder.lists.count == (passphrase ? 0 : 1))
        #expect(recorder.reads.count == (passphrase ? 1 : 0))
    }

    @Test("Cancelling an active download releases its handle and cannot write a passphrase")
    func cancellationReleasesDownload() async throws {
        let started = AsyncStream<Void>.makeStream()
        let blocked = AsyncStream<Void>.makeStream()
        let recorder = HomeStorageRecorder(onMetadata: {
            started.continuation.yield(())
            for await _ in blocked.stream {}
            try Task.checkCancellation()
        })
        let home = home(recorder)
        let operation = Task { try await home.passphrase(with: makeContext()) }
        var iterator = started.stream.makeAsyncIterator()
        _ = await iterator.next()
        operation.cancel()
        await #expect(throws: CancellationError.self) { try await operation.value }
        #expect(recorder.writes.isEmpty)
        #expect(recorder.reads.allSatisfy { handle in handle.cancelled })
        started.continuation.finish()
        blocked.continuation.finish()
    }
}
