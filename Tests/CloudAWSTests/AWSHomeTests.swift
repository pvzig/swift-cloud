import CloudCore
import Foundation
import SotoCore
import Testing

@testable import CloudAWS

@Suite("AWS home")
struct AWSHomeTests {
    @Test("Only S3's missing-key error means a home item is absent")
    func missingItemClassification() {
        #expect(AWS.Home.isItemNotFound(AWSResponseError(errorCode: "NoSuchKey")))
        // Without s3:ListBucket, S3 reports a missing key as AccessDenied, which is
        // indistinguishable from a denied read and must not create new state.
        #expect(AWS.Home.isItemNotFound(AWSResponseError(errorCode: "AccessDenied")) == false)
        #expect(AWS.Home.isItemNotFound(AWSResponseError(errorCode: "InternalError")) == false)
        #expect(AWS.Home.isItemNotFound(AWS.Home.Error.itemAccessDenied(bucket: "b", key: "k")) == false)
    }

    @Test("An access-denied read explains the missing permission")
    func accessDeniedGuidance() {
        let description =
            "\(AWS.Home.Error.itemAccessDenied(bucket: "swift-cloud-assets-1", key: "app/dev/state.json"))"
        #expect(description.contains("s3:ListBucket"))
        #expect(description.contains("s3://swift-cloud-assets-1/app/dev/state.json"))
    }

    private struct Snapshot: HomeProviderItem {
        let data: String
    }

    @Test("Home streams larger than 1 MiB decode with and without a content length", arguments: [true, false])
    func readLimit(knownLength: Bool) async throws {
        let snapshot = Snapshot(data: String(repeating: "x", count: 1_048_577))
        let data = try JSONEncoder().encode(snapshot)
        // Soto's buffered body bypasses the collection limit. Exercise a real stream.
        let chunks = AsyncStream<ByteBuffer> { continuation in
            continuation.yield(ByteBuffer(data: data.prefix(512 * 1024)))
            continuation.yield(ByteBuffer(data: data.dropFirst(512 * 1024)))
            continuation.finish()
        }
        let length = knownLength ? data.count : nil
        let body = AWSHTTPBody(asyncSequence: chunks, length: length)
        let decoded: Snapshot = try await AWS.Home.decodeItem(.init(body: body, contentLength: length.map(Int64.init)))
        #expect(decoded.data == snapshot.data)
    }
}
