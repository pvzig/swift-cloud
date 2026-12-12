import CloudSDK
import Foundation
import GoogleCloudStorage
import StorageRuntime
import Testing

@Suite("Bound Cloud Storage runtime")
struct BucketClientTests {
    @Test func preservesBytesAndGenerationPreconditions() async throws {
        let client = BucketClient(try BucketBinding(name: "example-assets"), client: Mock())
        let options = WriteObjectOptions.default.with {
            $0.preconditions = .init().with { $0.ifGenerationMatch = 0 }
        }
        let result = try await client.write(Data([0, 1, 255]), as: "nested/object", options: options)
        #expect(result.name == "nested/object")
        let handle = client.read("nested/object")
        var body = Data()
        for try await chunk in handle.body {
            body.append(chunk.data)
        }
        #expect(body == Data([0, 1, 255]))
    }

    struct Mock: StorageProtocol {
        func writeObject(
            _ source: some WriteObjectSource, to bucket: String, as objectName: String,
            options: WriteObjectOptions
        ) async throws -> GoogleCloudStorage.Object {
            #expect(bucket == "example-assets")
            #expect(objectName == "nested/object")
            #expect(options.preconditions?.ifGenerationMatch == 0)
            var source = source
            var body = Data()
            while let chunk = try await source.read(maxBytes: 2) {
                body.append(chunk.data)
            }
            #expect(body == Data([0, 1, 255]))
            return .init().with { $0.name = objectName }
        }

        func readObject(from bucket: String, object: String, options: ReadObjectOptions) -> any ReadObjectHandleProtocol
        {
            #expect(bucket == "example-assets")
            #expect(object == "nested/object")
            return Handle()
        }
    }

    struct Handle: ReadObjectHandleProtocol {
        var body: any AsyncSequence<ByteChunk, any Error> & Sendable {
            AsyncThrowingStream { continuation in
                continuation.yield(ByteChunk([0, 1]))
                continuation.yield(ByteChunk([255]))
                continuation.finish()
            }
        }
    }
}
