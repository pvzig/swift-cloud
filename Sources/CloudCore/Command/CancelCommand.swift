import ArgumentParser

extension Command {
    struct CancelCommand: RunCommand {
        static let configuration = CommandConfiguration(
            commandName: "cancel",
            abstract: "Cancel changes to your application"
        )

        @OptionGroup var options: Options

        func invoke(with context: Context) async throws {
            let spinner = UI.spinner(label: "Cancelling changes")
            defer { spinner.stop() }

            // Cancellation must reach the active local backend while the deploying
            // process owns the checkout and its latest checkpoint.
            let client = Pulumi.Client(context: context.name, stage: context.stage)
            let output = try await client.cancel(stage: context.stage)
            UI.writeBlock(output)
        }
    }
}
