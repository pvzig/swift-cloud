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
        let description = "\(AWS.Home.Error.itemAccessDenied(bucket: "swift-cloud-assets-1", key: "app/dev/state.json"))"
        #expect(description.contains("s3:ListBucket"))
        #expect(description.contains("s3://swift-cloud-assets-1/app/dev/state.json"))
    }

    @Test("Home items are read without the former 1 MiB cap")
    func readLimit() {
        #expect(AWS.Home.maximumItemSize >= 256 * 1024 * 1024)
    }
}
