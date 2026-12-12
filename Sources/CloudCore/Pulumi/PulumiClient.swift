import AsyncHTTPClient
import Foundation

// https://www.pulumi.com/docs/iac/download-install/versions/
public let PulumiClientVersion = "v3.209.0"

extension Pulumi {
    public struct Client: Sendable {
        public enum SetupError: Error {
            case downloadFailed
            case extractionFailed
        }

        public let context: String
        public let stage: String?

        public let version: String

        private let passphrase: String

        private let internalContext = InternalContext()

        public var isSetup: Bool {
            Files.fileExists(atPath: executablePath)
        }

        public init(
            context: String,
            stage: String? = nil,
            version: String = PulumiClientVersion,
            passphrase: String = "passphrase"
        ) {
            self.context = context
            self.stage = stage
            self.version = version
            self.passphrase = passphrase
        }
    }

    fileprivate actor InternalContext {
        private(set) var didNeedSetup: Bool = false

        func setDidNeedSetup() {
            self.didNeedSetup = true
        }
    }
}

extension Pulumi.Client {
    private var statePath: String {
        "\(Context.cloudDirectory)"
    }

    private var projectDirectory: String {
        "\(Context.cloudDirectory)/\(context)"
    }

    var workingDirectory: String {
        guard let stage else { return projectDirectory }
        return "\(projectDirectory)/stages/\(stage)"
    }

    private var configFilePath: String {
        "\(workingDirectory)/Pulumi.yaml"
    }

    private var pulumiPath: String {
        "\(Context.cloudBinDirectory)/pulumi-\(version)"
    }

    private var executablePath: String {
        "\(pulumiPath)/pulumi"
    }
}

extension Pulumi.Client {
    public func setup() async throws {
        await internalContext.setDidNeedSetup()

        let spinner = UI.spinner(label: "Installing Swift Cloud")
        defer { spinner.stop() }

        let arch = Architecture.current.pulumiArchitecture
        let platform = Platform.current.pulumiPlatform
        let url = "https://get.pulumi.com/releases/sdk/pulumi-\(version)-\(platform)-\(arch).tar.gz"

        // Create cli directory if it doesn't exist
        try Files.createDirectory(atPath: pulumiPath)

        // Download Pulumi CLI
        let downloadPath = "\(Context.cloudAssetsDirectory)/pulumi-\(version)-\(platform).tar.gz"

        let httpClient = HTTPClient.shared

        let request = HTTPClientRequest(url: url)
        let response = try await httpClient.execute(request, timeout: .seconds(120))

        guard response.status == .ok else {
            throw SetupError.downloadFailed
        }

        guard let contentLength = response.headers["content-length"].first.flatMap(Int.init) else {
            throw SetupError.downloadFailed
        }

        let body = try await response.body.collect(upTo: contentLength)
        let data = Data(body.readableBytesView)

        try Files.createFile(atPath: downloadPath, contents: data)

        // Extract the archive
        try await shellOut(
            to: .path("/usr/bin/tar"),
            arguments: ["-xzf", downloadPath, "-C", pulumiPath, "--strip-components=1"]
        )

        // Clean up the downloaded archive
        try Files.removeFile(atPath: downloadPath)

        // Verify that the Pulumi CLI was successfully installed
        guard Files.fileExists(atPath: executablePath) else {
            throw SetupError.extractionFailed
        }
    }
}

extension Pulumi.Client {
    @discardableResult
    public func invoke(
        command: String,
        arguments: [String] = [],
        onEvent: ShellEventHandler? = nil
    ) async throws -> String {
        try await run(
            [command] + arguments, in: workingDirectory, environment: environment(base: Files.currentEnvironment()),
            onEvent: onEvent)
    }

    /// Cancel addresses the local backend directly. It also works on a legacy
    /// workspace while another process is using the project's generated files.
    func cancel(stage: String) async throws -> String {
        var environment = environment(base: Files.currentEnvironment())
        environment["PULUMI_BACKEND_URL"] = URL(fileURLWithPath: statePath).absoluteString
        try Files.createDirectory(atPath: statePath)
        return try await run(
            ["cancel", "--yes", "--stack", "organization/\(context)/\(stage)"], in: statePath, environment: environment)
    }

    private func run(
        _ arguments: [String], in directory: String, environment: [String: String], onEvent: ShellEventHandler? = nil
    ) async throws -> String {
        if !isSetup {
            try await setup()
        }

        let (stdout, _) = try await shellOut(
            to: .path(.init(executablePath)),
            arguments: arguments + ["--non-interactive"],
            workingDirectory: directory,
            environment: environment,
            onEvent: onEvent
        )

        return stdout
    }

    func environment(base: [String: String]) -> [String: String] {
        // PATH is preserved so providers can reach credential helpers such as
        // gcloud, but plugins must come from the pinned installs rather than
        // whatever pulumi-language-* or pulumi-resource-* binaries are on PATH.
        var environment = base
        environment["PULUMI_IGNORE_AMBIENT_PLUGINS"] = "true"
        environment["PULUMI_CONFIG_PASSPHRASE"] = self.passphrase
        environment["PULUMI_SKIP_UPDATE_CHECK"] = "true"
        environment["PULUMI_EXPERIMENTAL"] = "true"
        environment["PULUMI_SKIP_CONFIRMATIONS"] = "true"

        return environment
    }
}

extension Pulumi.Client {
    @discardableResult
    func invokeOnStack(
        command: String,
        arguments: [String] = [],
        onEvent: ShellEventHandler? = nil
    ) async throws -> String {
        try await invoke(
            command: command, arguments: arguments + (stage.map { ["--stack", $0] } ?? []), onEvent: onEvent)
    }

    public func stack() async throws -> Pulumi.Stack {
        let output = try await invokeOnStack(command: "stack", arguments: ["export"])
        let decoder = JSONDecoder()
        decoder.configureISO8601DateDecoding()
        return try decoder.decode(Pulumi.Stack.self, from: .init(output.utf8))
    }

    public func stackOutputs() async throws -> [String: AnyCodable] {
        return try await stack().stackResource()?.outputs ?? [:]
    }
}

extension Pulumi.Client {
    public func installPlugins(_ plugins: [Pulumi.Plugin]) async throws {
        let reinstall = await internalContext.didNeedSetup
        for plugin in plugins {
            try await installPlugin(plugin, reinstall: reinstall)
        }
    }

    public func installPlugin(_ plugin: Pulumi.Plugin, reinstall: Bool = false) async throws {
        // Each CLI invocation costs a process launch, so skip plugins that are
        // already fully installed.
        if !reinstall && isInstalled(plugin) {
            return
        }
        var aguments = ["install", "resource", plugin.name, plugin.version, "--server", plugin.server, "--exact"]
        if reinstall {
            aguments.append("--reinstall")
        }
        try await invoke(command: "plugin", arguments: aguments)
    }

    func isInstalled(_ plugin: Pulumi.Plugin, environment: [String: String] = Files.currentEnvironment()) -> Bool {
        let pulumiHome = environment["PULUMI_HOME"] ?? "\(Files.userHomeDirectoryPath())/.pulumi"
        let pluginPath = "\(pulumiHome)/plugins/resource-\(plugin.name)-v\(plugin.version)"
        return Files.fileExists(atPath: pluginPath) && !Files.fileExists(atPath: "\(pluginPath).partial")
    }
}

extension Pulumi.Client {
    public func configure(_ provider: Provider) async throws {
        let (setArguments, removedKeys) = configurationArguments(provider)
        // Batch every key into at most two CLI invocations per provider.
        if !setArguments.isEmpty {
            try await invokeOnStack(command: "config", arguments: ["set-all"] + setArguments)
        }
        if !removedKeys.isEmpty {
            try await invokeOnStack(command: "config", arguments: ["rm-all"] + removedKeys)
        }
    }

    /// Persists inline credentials separately from the generated Pulumi project.
    func configureProjectSecrets(_ values: [String: String]) async throws {
        guard !values.isEmpty else { return }
        let arguments = values.sorted { $0.key < $1.key }.flatMap { key, value in
            ["--secret", "\(context):\(key)=\(value)"]
        }
        try await invokeOnStack(command: "config", arguments: ["set-all"] + arguments)
    }

    func configurationArguments(_ provider: Provider) -> (set: [String], remove: [String]) {
        var setArguments: [String] = []
        var removedKeys: [String] = []
        for (key, setting) in provider.settings.sorted(by: { $0.key < $1.key }) {
            let configKey = "\(provider.name):\(key)"
            guard let value = setting.value, !value.isEmpty else {
                removedKeys.append(configKey)
                continue
            }
            switch setting {
            case .secret:
                setArguments += ["--secret", "\(configKey)=\(value)"]
            case .plaintext:
                setArguments += ["--plaintext", "\(configKey)=\(value)"]
            }
        }
        return (setArguments, removedKeys)
    }
}

extension Pulumi.Client {
    public func writePulumiProject(_ project: Pulumi.Project) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.keyEncodingStrategy = .useDefaultKeys
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(project)
        try Files.createDirectory(atPath: workingDirectory)
        try data.write(to: URL(fileURLWithPath: configFilePath), options: .atomic)
        guard let stage else { return }
        let legacyDirectory = URL(fileURLWithPath: projectDirectory, isDirectory: true)
        let filename = "Pulumi.\(stage).yaml"
        let source = legacyDirectory.appending(path: filename)
        let destination = URL(fileURLWithPath: workingDirectory, isDirectory: true).appending(path: filename)
        let manager = FileManager.default
        if manager.fileExists(atPath: source.path) {
            let attributes = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            if attributes.isSymbolicLink == true {
                // Preserve user-managed links and their original relative paths.
                if !manager.fileExists(atPath: destination.path) {
                    try manager.copyItem(at: source.resolvingSymlinksInPath(), to: destination)
                }
            } else if attributes.isRegularFile == true, !manager.fileExists(atPath: destination.path) {
                // Moving preserves the original encryption salt, settings and file permissions.
                try manager.moveItem(at: source, to: destination)
            } else if attributes.isRegularFile == true,
                try destination.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true,
                manager.contentsEqual(atPath: source.path, andPath: destination.path)
            {
                // A previous run copied this file before retirement was implemented.
                try manager.removeItem(at: source)
            }
        }
        try retireGeneratedProject(at: legacyDirectory.appending(path: "Pulumi.yaml"), encoder: encoder)
    }

    private func retireGeneratedProject(at url: URL, encoder: JSONEncoder) throws {
        guard FileManager.default.fileExists(atPath: url.path),
            try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
        else { return }
        let data = try Data(contentsOf: url)
        // Swift Cloud wrote this exact six-field JSON project using JSONEncoder.
        // Preserve other Pulumi projects, including customized YAML or JSON.
        guard let project = try? JSONDecoder().decode([String: AnyCodable].self, from: data),
            Set(project.keys) == ["name", "runtime", "backend", "resources", "variables", "outputs"],
            project["name"]?.value as? String == context,
            project["runtime"]?.value as? String == "yaml",
            project["backend"]?.value as? [String: String] == ["url": "file://\(statePath)"],
            project["resources"]?.value is [String: Any], project["variables"]?.value is [String: Any],
            project["outputs"]?.value is [String: Any], try encoder.encode(project) == data
        else { return }
        try FileManager.default.removeItem(at: url)
    }
}

extension Pulumi.Client {
    public func upsertStack(stage: String) async throws {
        try Files.createDirectory(atPath: statePath)
        try await invoke(command: "stack", arguments: ["select", stage, "--create"])
    }
}

extension Pulumi.Client {
    public func localProjectBackend() -> Pulumi.Project.Backend {
        .init(url: .local(path: statePath))
    }
}
