import ArgumentParser
import Foundation

extension Command {
    struct RemoveCommand: RunCommand {
        static let configuration = CommandConfiguration(
            commandName: "remove",
            abstract: "Remove your application"
        )

        @OptionGroup var options: Options

        func invoke(with context: Context) async throws {
            try await update(
                with: context, label: "Removing application", command: "destroy",
                arguments: ["--continue-on-error", "--skip-preview", "--yes"])
        }
    }
}
