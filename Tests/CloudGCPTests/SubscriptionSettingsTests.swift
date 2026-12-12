import Foundation
import Testing

@testable import CloudCore
@testable import CloudGCP

@Suite("GCP subscription delivery settings")
struct SubscriptionSettingsTests {
    @Test func pullDeliverySettings() throws {
        let context = makeContext()
        _ = GCP.Subscription(
            "worker", topic: GCP.Topic("events", context: context),
            messageRetention: .seconds(86_400),
            enableMessageOrdering: true,
            enableExactlyOnceDelivery: true,
            filter: "attributes.kind = \"created\"",
            retainAcknowledgedMessages: true,
            context: context
        )
        let subscription = try properties(type: "gcp:pubsub:Subscription", in: context)
        #expect(subscription["enableMessageOrdering"] as? Bool == true)
        #expect(subscription["enableExactlyOnceDelivery"] as? Bool == true)
        #expect(subscription["filter"] as? String == "attributes.kind = \"created\"")
        #expect(subscription["retainAckedMessages"] as? Bool == true)
        #expect(subscription["pushConfig"] is NSNull)
    }

    @Test func defaultsKeepAtLeastOnceDelivery() throws {
        let context = makeContext()
        _ = GCP.Subscription("worker", topic: GCP.Topic("events", context: context), context: context)
        let subscription = try properties(type: "gcp:pubsub:Subscription", in: context)
        #expect(subscription["enableExactlyOnceDelivery"] as? Bool == false)
        #expect(subscription["enableMessageOrdering"] as? Bool == false)
        #expect(subscription["retainAckedMessages"] as? Bool == false)
        #expect(subscription["filter"] is NSNull)
    }

    @Test func exactlyOncePushRejected() async {
        await #expect(processExitsWith: .failure) {
            let context = makeContext()
            _ = GCP.Subscription(
                "worker", topic: GCP.Topic("events", context: context),
                delivery: .push(
                    endpoint: "https://example.com", serviceAccount: GCP.ServiceAccount("push", context: context),
                    audience: "https://example.com"
                ),
                enableExactlyOnceDelivery: true,
                context: context
            )
        }
    }
}
