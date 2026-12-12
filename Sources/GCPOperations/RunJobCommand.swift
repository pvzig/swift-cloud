import ArgumentParser
import GoogleCloudRunV2

struct RunJobCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "run-job",
        abstract: "Start a new Cloud Run job execution. This command changes cloud state."
    )
    @OptionGroup var options: JobOptions
    @Flag(help: "Wait for the execution result. Cancelling this command does not cancel the remote execution.")
    var wait = false

    func run() async throws {
        let client = try JobsClient(options.location.clientOptions)
        let request = RunJobRequest().with { $0.name = options.name }
        if wait {
            let execution = try await client.runJobPollingUntilDone(request: request)
            print(execution.name)
            print(
                "Tasks: \(execution.succeededCount) succeeded, \(execution.failedCount) failed, \(execution.cancelledCount) cancelled"
            )
            for condition in execution.conditions {
                print("\(condition.type): \(condition.state) \(condition.message)")
            }
        } else {
            let operation = try await client.runJob(request: request)
            print(operation.name)
        }
    }
}
