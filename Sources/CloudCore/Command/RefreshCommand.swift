import ArgumentParser
import Foundation

extension Command {
    struct RefreshCommand: RunCommand {
        static let configuration = CommandConfiguration(
            commandName: "refresh",
            abstract: "Refresh your application"
        )

        @OptionGroup var options: Options

        func invoke(with context: Context) async throws {
            try await update(
                with: context, label: "Refreshing application state", command: "refresh",
                arguments: ["--clear-pending-creates", "--skip-preview", "--yes"])
        }
    }
}
