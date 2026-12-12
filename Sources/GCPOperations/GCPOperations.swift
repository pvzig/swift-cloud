import ArgumentParser

@main
struct GCPOperations: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "gcp",
        abstract: "Inspect Cloud Run resources and explicitly execute jobs using Application Default Credentials.",
        subcommands: [ServicesCommand.self, JobCommand.self, RunJobCommand.self]
    )
}
