import CloudSDK
import Testing

@Suite("Portable runtime bindings")
struct BindingTests {
    @Test func canonicalNames() throws {
        let topic = try TopicBinding(project: "other-project", name: "events")
        #expect(topic.id == "projects/other-project/topics/events")
        #expect(try TopicBinding(id: topic.id) == topic)
        let subscription = try SubscriptionBinding(project: "12345", name: "worker")
        #expect(subscription.id == "projects/12345/subscriptions/worker")
        let queue = try QueueBinding(project: "example", location: "us-east1", name: "jobs")
        #expect(try queue.taskName("once") == "projects/example/locations/us-east1/queues/jobs/tasks/once")
        let secret = try SecretBinding(project: "example", name: "api-key")
        #expect(try secret.versionName() == "projects/example/secrets/api-key/versions/latest")
        #expect(try secret.versionName("7") == "projects/example/secrets/api-key/versions/7")
        let job = try JobBinding(project: "example", location: "us-east1", name: "batch")
        #expect(
            try job.executionName("batch-123") == "projects/example/locations/us-east1/jobs/batch/executions/batch-123")
        #expect(try BucketBinding(name: "example-assets").name == "example-assets")
    }

    @Test(arguments: [
        "events", "projects//topics/events", "projects/p/subscriptions/events",
        "projects/p/topics/events/extra", "projects/p/topics/../events", "projects/p/topics/a?b",
        "projects/p/topics/*", "projects/-/topics/events", "projects/p/topics/event*",
    ])
    func invalidTopicNames(id: String) {
        #expect(throws: BindingError.self) { try TopicBinding(id: id) }
    }

    @Test func childNamesCannotChangeParents() throws {
        let secret = try SecretBinding(project: "example", name: "api-key")
        #expect(throws: BindingError.self) { try secret.versionName("../other") }
        let queue = try QueueBinding(project: "example", location: "us-east1", name: "jobs")
        #expect(throws: BindingError.self) { try queue.taskName("other/tasks/a") }
    }

    @Test func checkedEnvironmentSnapshot() throws {
        let environment = ResourceEnvironment([
            "TOPIC_EVENTS_ID": "projects/example/topics/events",
            "EMPTY": "",
        ])
        let topic = try TopicBinding(id: environment.require("TOPIC_EVENTS_ID"))
        #expect(topic.project == "example")
        #expect(throws: BindingError.missingEnvironmentVariable("MISSING")) {
            try environment.require("MISSING")
        }
        #expect(throws: BindingError.missingEnvironmentVariable("EMPTY")) {
            try environment.require("EMPTY")
        }
    }
}
