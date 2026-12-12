import ArgumentParser
import Foundation

extension Command {
    struct BuildCommand: RunCommand {
        static let configuration = CommandConfiguration(
            commandName: "build",
            abstract: "Build your project"
        )

        @OptionGroup var options: Options

        func invoke(with context: Context) async throws {
            let spinner = UI.spinner(label: "Building")
            do {
                _ = try await context.project.build()
                try await context.prepareAssets()
                try await context.buildTargets()
                spinner.stop()
            } catch {
                spinner.stop()
                throw error
            }
        }
    }
}

extension Context {
    func prepareAssets() async throws {
        for prepare in store.preparations { try await prepare(self) }
    }

    func buildTargets() async throws {
        try writeSDKResources(Array(store.links.values))
        for build in store.builds { try await build(self) }
    }
}
