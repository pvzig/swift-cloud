import ArgumentParser

// Keep the executable entry point out of the test bundle. Use an async
// context to select ArgumentParser's asynchronous main overload.
package func runGCPCommand() async {
    await GCPOperations.main()
}

struct GCPOperations: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "gcp",
        abstract: "Inspect Cloud Run resources and explicitly execute jobs using Application Default Credentials.",
        subcommands: [ServicesCommand.self, JobCommand.self, RunJobCommand.self]
    )
}
