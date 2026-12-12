import Foundation
import PackagePlugin

/// Contributes the deployment's generated accessors to CloudSDK without modifying its package.
@main
struct ResourceAccessors: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) throws -> [Command] {
        let input: URL
        if let path = ProcessInfo.processInfo.environment["SWIFT_CLOUD_SDK_RESOURCES"] {
            input = URL(filePath: path)
        } else {
            guard let source = localSource(for: context) else { return [] }
            input = source
        }
        let output = context.pluginWorkDirectoryURL.appending(path: "Resources.swift")
        return [
            .buildCommand(
                displayName: "Include CloudSDK resource accessors",
                executable: URL(filePath: "/bin/cp"),
                arguments: [input.path, output.path],
                inputFiles: [input],
                outputFiles: [output]
            )
        ]
    }

    // SwiftPM places its default scratch directory in the consumer package. Deployment
    // builds supply an explicit input, including when the compiler runs in Docker.
    private func localSource(for context: PluginContext) -> URL? {
        var directory = context.pluginWorkDirectoryURL
        while directory.path != "/" {
            if FileManager.default.fileExists(atPath: directory.appending(path: "Package.swift").path) {
                let source = directory.appending(path: ".cloud/sdk/Resources.swift")
                return FileManager.default.fileExists(atPath: source.path) ? source : nil
            }
            directory.deleteLastPathComponent()
        }
        return nil
    }
}
