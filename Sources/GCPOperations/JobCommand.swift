import ArgumentParser
import GoogleCloudRunV2

struct JobCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "job", abstract: "Inspect a deployed Cloud Run job.")
    @OptionGroup var options: JobOptions

    func run() async throws {
        let client = try JobsClient(options.location.clientOptions)
        let job = try await client.getJob(request: .init().with { $0.name = options.name })
        print(job.name)
        if let condition = job.terminalCondition {
            print("\(condition.type): \(condition.state) \(condition.message)")
        }
        for condition in job.conditions {
            print("\(condition.type): \(condition.state) \(condition.message)")
        }
    }
}
