import Testing

@testable import CloudCore
@testable import CloudGCP

@Suite("GCP runtime binding metadata")
struct RuntimeBindingTests {
    @Test func canonicalIdentifiersRespectResourceProviders() throws {
        let context = makeContext()
        let provider = GCP.Provider("other", projectID: "other-project", region: .usCentral1, context: context)
        let options = Resource.Options(provider: provider)
        let topic = GCP.Topic("events", options: options, context: context)
        let subscription = GCP.Subscription("worker", topic: topic, options: options, context: context)
        let secret = GCP.Secret("api-key", options: options, context: context)
        let queue = GCP.TaskQueue("jobs", options: options, context: context)
        let job = GCP.CloudRunJob("batch", image: "example/batch", options: options, context: context)

        #expect(subscription.subscriptionID == "projects/other-project/subscriptions/testing-worker")
        #expect(subscription.id.description == "${testing-worker.id}")
        #expect(subscription.environmentVariables["SUBSCRIPTION_WORKER_ID"]?.description == subscription.subscriptionID)
        #expect(subscription.environmentVariables["SUBSCRIPTION_WORKER_PROJECT"]?.description == "other-project")
        #expect(secret.environmentVariables["SECRET_API_KEY_NAME"]?.description == "${testing-api-key.secretId}")
        #expect(
            secret.environmentVariables["SECRET_API_KEY_ID"]?.description
                == "projects/other-project/secrets/${testing-api-key.secretId}")
        #expect(secret.environmentVariables["SECRET_API_KEY_PROJECT"]?.description == "other-project")
        #expect(topic.environmentVariables["TOPIC_EVENTS_PROJECT"]?.description == "other-project")
        #expect(queue.environmentVariables["QUEUE_JOBS_PROJECT"]?.description == "other-project")
        #expect(job.id == "projects/other-project/locations/us-central1/jobs/testing-batch")
        #expect(job.environmentVariables["JOB_BATCH_ID"]?.description == job.id)
    }

    @Test func pushSubscriptionBindingDoesNotIntroduceConsumerCycle() throws {
        let context = makeContext()
        let identity = GCP.ServiceAccount("worker", context: context)
        let service = GCP.CloudRunService("worker", image: "example/worker", serviceAccount: identity, context: context)
        let subscription = GCP.Subscription(
            "events", topic: GCP.Topic("topic", context: context),
            delivery: .push(endpoint: service.url, serviceAccount: identity, audience: service.url),
            context: context
        )
        service.link(subscription)
        #expect(
            service.environment.values["SUBSCRIPTION_EVENTS_ID"]?.description
                == "projects/example-project/subscriptions/testing-events")
        let dependencies = service.service.pulumiProjectResources().values.first?.options?.dependsOn ?? []
        #expect(!dependencies.map(\.description).contains("${testing-events-subscriber-worker-service-account}"))
        #expect(!service.environment.values.values.contains { $0.description.contains("${testing-events.") })
    }

    @Test func linkingJobGrantsExecutionWithoutOverrides() throws {
        let context = makeContext()
        let identity = GCP.ServiceAccount("caller", context: context)
        let job = GCP.CloudRunJob("batch", image: "example/batch", context: context)
        let service = GCP.CloudRunService("caller", image: "example/caller", serviceAccount: identity, context: context)
            .link(job)
        #expect(service.environment.values["JOB_BATCH_ID"]?.description == job.id)
        let grant = try properties(type: "gcp:cloudrunv2:JobIamMember", in: context)
        #expect(grant["role"] as? String == "roles/run.invoker")
    }
}
