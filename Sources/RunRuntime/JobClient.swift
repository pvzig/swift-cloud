import CloudSDK
import GoogleCloudRunV2
import GoogleGax
import GoogleLongRunning

/// Runtime job operations through caller-owned SDK clients. Running a job starts
/// an execution; it does not modify the infrastructure definition.
public struct JobClient: Sendable {
    public let binding: JobBinding
    private let jobs: any GoogleCloudRunV2.Clients.JobsProtocol
    private let executions: any GoogleCloudRunV2.Clients.ExecutionsProtocol

    public init(
        _ binding: JobBinding,
        jobs: any GoogleCloudRunV2.Clients.JobsProtocol,
        executions: any GoogleCloudRunV2.Clients.ExecutionsProtocol
    ) {
        self.binding = binding
        self.jobs = jobs
        self.executions = executions
    }

    /// Returns the long-running operation immediately. Overrides require the
    /// separate `run.jobs.runWithOverrides` permission.
    public func run(
        overrides: RunJobRequest.Overrides? = nil,
        validateOnly: Bool = false,
        options: RequestOptions = .init()
    ) async throws -> GoogleLongRunning.Operation {
        try await jobs.runJob(
            request: runRequest(overrides: overrides, validateOnly: validateOnly),
            options: options
        )
    }

    /// Uses the SDK's polling and cancellation behavior. Inspect execution
    /// conditions/task counts to determine the workload's outcome.
    public func runAndWait(
        overrides: RunJobRequest.Overrides? = nil,
        options: RequestOptions = .init()
    ) async throws -> Execution {
        try await jobs.runJobPollingUntilDone(
            request: runRequest(overrides: overrides, validateOnly: false),
            options: options
        )
    }

    /// Inspection requires `run.jobs.get`, independently of execution grants.
    public func inspect(options: RequestOptions = .init()) async throws -> Job {
        try await jobs.getJob(request: .init().with { $0.name = binding.id }, options: options)
    }

    /// Accepts an execution's short name and scopes it to this job.
    public func execution(
        _ name: String,
        options: RequestOptions = .init()
    ) async throws -> Execution {
        let id = try binding.executionName(name)
        return try await executions.getExecution(
            request: .init().with { $0.name = id },
            options: options
        )
    }

    private func runRequest(
        overrides: RunJobRequest.Overrides?,
        validateOnly: Bool
    ) -> RunJobRequest {
        .init().with {
            $0.name = binding.id
            $0.overrides = overrides
            $0.validateOnly = validateOnly
        }
    }
}
