import CloudSDK
import GoogleCloudRunV2
import GoogleGax
import GoogleLongRunning
import RunRuntime
import Testing

@Suite("Bound Cloud Run job runtime")
struct JobClientTests {
    @Test func separatesStartingPollingAndInspection() async throws {
        let binding = try JobBinding(project: "example", location: "us-east1", name: "batch")
        let mock = Mock()
        let client = JobClient(binding, jobs: mock, executions: ExecutionsMock())
        let overrides = RunJobRequest.Overrides().with { $0.taskCount = 3 }
        let operation = try await client.run(overrides: overrides, validateOnly: true)
        #expect(operation.name == "operation-1")
        #expect(await mock.runRequest?.name == binding.id)
        #expect(await mock.runRequest?.validateOnly == true)
        #expect(await mock.runRequest?.overrides == overrides)
        #expect(await mock.pollCount == 0)
        let finished = try await client.runAndWait(overrides: overrides)
        #expect(finished.succeededCount == 3)
        #expect(await mock.pollCount == 1)
        #expect(await mock.runRequest?.validateOnly == false)
        #expect(try await client.inspect().name == binding.id)
        #expect(try await client.execution("batch-abc").name == "\(binding.id)/executions/batch-abc")
    }

    actor Mock: GoogleCloudRunV2.Clients.JobsProtocol {
        var runRequest: RunJobRequest?
        var pollCount = 0

        func runJob(request: RunJobRequest, options: RequestOptions) async throws -> GoogleLongRunning.Operation {
            runRequest = request
            return .init().with { $0.name = "operation-1" }
        }

        func runJobPollingUntilDone(request: RunJobRequest, options: RequestOptions) async throws -> Execution {
            runRequest = request
            pollCount += 1
            return .init().with { $0.succeededCount = 3 }
        }

        func getJob(request: GetJobRequest, options: RequestOptions) async throws -> Job {
            .init().with { $0.name = request.name }
        }

    }

    struct ExecutionsMock: GoogleCloudRunV2.Clients.ExecutionsProtocol {
        func getExecution(request: GetExecutionRequest, options: RequestOptions) async throws -> Execution {
            .init().with { $0.name = request.name }
        }
    }
}
