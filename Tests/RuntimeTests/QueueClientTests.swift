import CloudSDK
import Foundation
import GoogleCloudTasksV2
import GoogleGax
import GoogleWKT
import TasksRuntime
import Testing

@Suite("Bound Cloud Tasks runtime")
struct QueueClientTests {
    @Test func preservesPayloadScheduleAndAuthentication() async throws {
        let binding = try QueueBinding(project: "example", location: "us-east1", name: "jobs")
        let timestamp = try WKTTimestamp(seconds: 1_900_000_000, nanos: 123_000_000)
        let http = HttpRequest().with {
            $0.url = "https://worker.example/tasks"
            $0.httpMethod = .post
            $0.body = Data([0, 1, 255])
            $0.headers = ["Content-Type": "application/octet-stream"]
            $0.authorizationHeader = .oidcToken(
                .init().with {
                    $0.serviceAccountEmail = "dispatcher@example.iam.gserviceaccount.com"
                    $0.audience = "https://worker.example"
                })
        }
        let mock = Mock()
        let result = try await QueueClient(binding, client: mock).enqueueHTTP(
            http, taskID: "deduplicated", scheduleTime: timestamp,
            options: .init().with { $0.attemptTimeout = .seconds(7) }
        )
        let sent = try #require(await mock.request)
        #expect(sent.parent == binding.id)
        #expect(sent.task?.name == "\(binding.id)/tasks/deduplicated")
        #expect(sent.task?.messageType == .httpRequest(http))
        #expect(sent.task?.scheduleTime == timestamp)
        #expect(await mock.timeout == .seconds(7))
        #expect(result.name == "created")
    }

    @Test func rejectsTaskInAnotherQueueBeforeSending() async throws {
        let binding = try QueueBinding(project: "example", location: "us-east1", name: "jobs")
        let mock = Mock()
        let task = GoogleCloudTasksV2.Task().with {
            $0.name = "projects/example/locations/us-east1/queues/other/tasks/a"
        }
        await #expect(throws: CloudSDK.BindingError.self) {
            try await QueueClient(binding, client: mock).enqueue(task)
        }
        #expect(await mock.request == nil)
    }

    actor Mock: GoogleCloudTasksV2.Clients.CloudTasksProtocol {
        var request: CreateTaskRequest?
        var timeout: Duration?

        func createTask(request: CreateTaskRequest, options: RequestOptions) async throws -> GoogleCloudTasksV2.Task {
            self.request = request
            timeout = options.attemptTimeout
            return .init().with { $0.name = "created" }
        }
    }
}
