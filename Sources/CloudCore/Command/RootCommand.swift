import ArgumentParser
import ConsoleKitTerminal
import Foundation

struct Command: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "A utility to deploy Swift applications to the cloud.",
        subcommands: [
            BuildCommand.self,
            CancelCommand.self,
            DeployCommand.self,
            OutputsCommand.self,
            PreviewCommand.self,
            RefreshCommand.self,
            RemoveCommand.self,
        ]
    )
}

extension Command {
    struct Options: ParsableArguments {
        @Option var stage: String? = nil
    }
}

extension Command {
    protocol RunCommand: ParsableCommand {
        var options: Options { get }

        func invoke(with context: Context) async throws

    }
}

extension Command {
    enum Preparation { case inspect, update, deploy }

    struct Prepared {
        let context: Context
        let client: Pulumi.Client
        let previousStateDigest: String?
    }
}

extension Command.RunCommand {
    func stage() async throws -> String {
        if let stage = options.stage {
            return stage
        }
        return try await Git.currentBranch()
    }
}

extension Command.RunCommand {
    func prepare(with context: Context, for action: Command.Preparation = .inspect) async throws -> Command.Prepared {
        // Bootstrap the home
        try await context.home.bootstrap(with: context)

        // Restore external state if available, and fetch the passphrase. The two
        // home items are independent, so fetch them concurrently.
        async let pulledState = context.home.pullState(context: context, retryPublication: action != .inspect)
        async let passphrase = context.home.passphrase(with: context)
        let previousStateDigest = try await pulledState

        // Create pulumi client with passphrase
        let client = Pulumi.Client(
            context: context.name,
            stage: context.stage,
            passphrase: try await passphrase
        )

        // Generate the project resources and collect outputs
        var outputs = try await context.project.build()

        // Merge outputs
        outputs.merge(context.store.outputs)

        // Build the pulumi project
        let pulumiProject = Pulumi.Project(
            name: context.name,
            runtime: .yaml,
            backend: client.localProjectBackend(),
            config: context.store.projectSecretDefinitions,
            resources: context.store.pulumiResources(),
            variables: try context.store.pulumiVariables(),
            outputs: outputs.pulumiProjectOutputs()
        )

        // Write pulumi configuration files
        try client.writePulumiProject(pulumiProject)

        // Write generated files that providers read, even during preview
        try await context.prepareAssets()

        // Execute any builds
        if action == .deploy {
            try await context.buildTargets()
        }

        // Upsert our stack
        try await client.upsertStack(stage: context.stage)

        try await client.configureProjectSecrets(context.store.projectSecrets)

        // Configure all providers
        let providers = context.project.providers
        try await client.installPlugins(context.store.pluginsToInstall(for: providers))
        for provider in providers {
            try await client.configure(provider)
        }

        // Update gitignore
        try? Git.updateGitignore()

        return Command.Prepared(
            context: context,
            client: client,
            previousStateDigest: previousStateDigest
        )
    }
}

extension Command.RunCommand {
    func update(with context: Context, label: String, command: String, arguments: [String]) async throws {
        let output: String
        do {
            let spinner = UI.spinner(label: label)
            defer { spinner.stop() }
            let prepared = try await prepare(with: context, for: .update)
            output = try await prepared.mutate(
                command, arguments: arguments, onEvent: { spinner.push($0.string()) })
        }
        UI.writeBlock(output)
    }

    func execute(context: Context) async throws {
        try await Context.$current.withValue(context) {
            UI.writeHeader()
            if self is Command.CancelCommand {
                try await invoke(with: context)
            } else {
                try await WorkspaceLock.withLock(at: Context.cloudDirectory) {
                    try await invoke(with: context)
                }
            }
            UI.writeFooter()
        }
    }
}

extension Command.Prepared {
    /// Only an operation that has reached the Pulumi mutation may publish a checkpoint.
    func mutate(_ command: String, arguments: [String], onEvent: ShellEventHandler?) async throws -> String {
        try await StackCheckpoint(context: context).withMutation(
            home: context.home, context: context, baseDigest: previousStateDigest
        ) {
            try await client.invokeOnStack(command: command, arguments: arguments, onEvent: onEvent)
        }
    }
}
