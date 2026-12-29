import ArgumentParser
import GoogleCloudRunV2
import GoogleGax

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
            // The SDK normally backs off to five minutes between polls. Keep
            // the interactive CLI responsive even when a job takes a while.
            let polling = ExponentialBackoffConfig().with {
                $0.initialDelay = .seconds(1)
                $0.maximumDelay = .seconds(10)
            }
            let execution = try await client.runJobPollingUntilDone(
                request: request,
                options: .init().with { $0.pollingBackoffPolicy = ExponentialBackoff(clamping: polling) }
            )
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
