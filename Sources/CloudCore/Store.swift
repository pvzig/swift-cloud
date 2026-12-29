import Synchronization

/// Synchronous graph registration shared by the tasks building one project.
public final class Store: Sendable {
    public typealias Operation = @Sendable (Context) async throws -> Void

    private struct PluginPin {
        let primary: Pulumi.Plugin
        let alternate: Pulumi.Plugin
        var resources: Set<String> = []
    }

    private struct State: Sendable {
        var resources: [String: Resource] = [:]
        var resourceOrder: [String] = []
        var sharedScopes: [String: String] = [:]
        var options: [String: Resource.Options] = [:]
        var variables: [any VariableProvider] = []
        var builds: [Operation] = []
        var buildKeys: Set<String> = []
        var preparations: [Operation] = []
        var pluginPins: [String: PluginPin] = [:]
        var versionedProviders: [String: Resource] = [:]
        var environments: [Environment] = []
        var projectSecrets: [String: String] = [:]
        var outputs: [String: Output<String>] = [:]
        var links: [String: LinkProperties] = [:]
    }

    private let state = Mutex(State())

    var resources: [Resource] { state.withLock { state in state.resourceOrder.compactMap { state.resources[$0] } } }
    var variables: [any VariableProvider] { state.withLock { $0.variables } }
    var builds: [Operation] { state.withLock { $0.builds } }
    var preparations: [Operation] { state.withLock { $0.preparations } }
    var environments: [Environment] { state.withLock { $0.environments } }
    var outputs: [String: Output<String>] { state.withLock { $0.outputs } }
    var links: [String: LinkProperties] { state.withLock { $0.links } }

    var projectSecrets: [String: String] { state.withLock { $0.projectSecrets } }

    /// Pulumi YAML cannot discover multiple versions of the same plugin reliably.
    /// Install both, even when the project uses only explicit provider resources.
    func pluginsToInstall(for providers: [Provider]) -> [Pulumi.Plugin] {
        let configured = providers.flatMap { [$0.plugin] + $0.dependencies }
        let pins = state.withLock { $0.pluginPins.values.sorted { $0.primary.name < $1.primary.name } }
        var seen = Set<Pulumi.Plugin>()
        return (configured + pins.flatMap { [$0.primary, $0.alternate] }).filter { seen.insert($0).inserted }
    }

    var projectSecretDefinitions: Pulumi.Project.Config? {
        let values = projectSecrets
        return values.isEmpty ? nil : values.mapValues { _ in .init(type: "string", secret: true) }
    }

    /// Registers a credential for encrypted stack configuration and returns its
    /// Pulumi YAML reference. The key is stable across credential rotations.
    public func projectSecret(_ value: String?, owner: String, property: String) -> String? {
        guard let value, !value.isEmpty else { return value }
        let key = "swiftCloudSecret_\(digest(owner, property, length: 32))"
        state.withLock { $0.projectSecrets[key] = value }
        return "${\(key)}"
    }

    /// Snapshot the registry before rendering because each resource reads its
    /// merged options from this store.
    func pulumiResources() -> Pulumi.Project.Resources {
        let resources = state.withLock { $0.resources }
        return resources.mapValues(\.pulumiDefinition)
    }

    /// Looks up a declaration by its original name, including custom name limits.
    public func resource(type: String, chosenName: String) -> Resource? {
        state.withLock { $0.resources.values.first { $0.type == type && $0.chosenName == chosenName } }
    }

    public func track(_ resource: Resource) {
        _ = register(resource, sharedScope: nil)
    }

    /// Ordinary resources have one owner. Only explicit shared declarations with the
    /// same scope, type and chosen name can contribute to an existing logical name.
    func register(_ resource: Resource, sharedScope: String?) -> Resource {
        let name = resource.internalName
        return state.withLock { state in
            if let existing = state.resources[name] {
                guard let sharedScope, state.sharedScopes[name] == sharedScope,
                    existing.chosenName == resource.chosenName, existing.type == resource.type,
                    existing.existingId == resource.existingId
                else {
                    preconditionFailure(
                        "Resources '\(existing.chosenName)' (\(existing.type)) and '\(resource.chosenName)' (\(resource.type)) both declare '\(name)'. Give them distinct logical names."
                    )
                }

                var merged = state.options[name] ?? existing.options ?? .init()
                let dependencies = (resource.options?.dependsOn ?? []) + (resource.dependsOn ?? [])
                if !dependencies.isEmpty {
                    merged.dependsOn = (merged.dependsOn ?? []) + dependencies
                }
                if let protect = resource.options?.protect {
                    merged.protect = merged.protect == true || protect
                }
                if !dependencies.isEmpty || resource.options?.protect != nil {
                    state.options[name] = merged
                }
                return existing
            }
            state.resourceOrder.append(name)
            state.resources[name] = resource
            state.sharedScopes[name] = sharedScope
            return resource
        }
    }

    public func addDependencies(_ dependencies: [any ResourceProvider], to resource: Resource) {
        guard !dependencies.isEmpty else { return }
        mergeOptions(.dependsOn(dependencies), into: resource)
    }

    public func mergeOptions(_ options: Resource.Options?, into resource: Resource) {
        guard let options else { return }
        state.withLock { state in
            let name = resource.internalName
            precondition(state.resources[name] != nil && resource.context.store === self, "untracked resource")
            var merged = state.options[name] ?? resource.options ?? .init()
            merged.dependsOn = (merged.dependsOn ?? []) + (options.dependsOn ?? [])
            if let protect = options.protect { merged.protect = merged.protect == true || protect }
            if let provider = options.provider {
                if let existingProvider = merged.provider {
                    precondition(
                        existingProvider.output.description == provider.output.description,
                        "one logical resource cannot use two providers")
                }
                merged.provider = provider
            }
            state.options[name] = merged
        }
    }

    func renderOptions(for resource: Resource) -> Resource.Options? {
        state.withLock { state in
            var options = state.options[resource.internalName] ?? resource.options
            if let provider = state.versionedProviders[resource.internalName] {
                options?.provider = provider
            }
            return options
        }
    }

    public func track(_ variable: any VariableProvider) {
        state.withLock { $0.variables.append(variable) }
    }

    public func track(_ link: any LinkMetadataProvider) {
        guard let properties = link.properties else { return }
        let key = "\(properties.type):\(properties.name)"
        state.withLock { $0.links[key] = properties }
    }

    public func track(_ environment: Environment) {
        state.withLock { $0.environments.append(environment) }
    }

    public func setOutput(_ output: String, value: Output<String>) {
        state.withLock { $0.outputs[output] = value }
    }

    public func build(_ operation: @escaping Operation) {
        state.withLock { $0.builds.append(operation) }
    }

    public func build(key: String, _ operation: @escaping Operation) {
        state.withLock {
            if $0.buildKeys.insert(key).inserted { $0.builds.append(operation) }
        }
    }

    public func prepare(_ operation: @escaping Operation) {
        state.withLock { $0.preparations.append(operation) }
    }

    /// Pin an alternate release to selected resources. Pulumi YAML can use a lone
    /// version constraint as the default for every resource in that package.
    package func usePlugin(_ plugin: Pulumi.Plugin, insteadOf primary: Pulumi.Plugin, for resource: Resource) {
        precondition(plugin.name == primary.name && resource.context.store === self)
        // An explicit provider owns the plugin version. Share a versioned
        // instance with its original configuration, leaving other users alone.
        let provider = resource.options?.provider.map { original in
            Resource.shared(
                name: "\(original.resource.chosenName)-v\(plugin.version)",
                type: original.resource.type,
                properties: original.resource.properties,
                options: nil,
                context: resource.context,
                dependsOn: [original]
            )
        }
        state.withLock { state in
            let key = plugin.name
            if let pin = state.pluginPins[key] {
                precondition(pin.alternate == plugin && pin.primary == primary)
            } else {
                state.pluginPins[key] = PluginPin(primary: primary, alternate: plugin)
            }
            state.pluginPins[key]?.resources.insert(resource.internalName)
            if let provider {
                state.pluginPins[key]?.resources.insert(provider.internalName)
                state.versionedProviders[resource.internalName] = provider
            }
        }
    }

    func pluginVersion(for token: String, resourceName: String? = nil) -> String? {
        state.withLock { state in
            guard !state.pluginPins.isEmpty else { return nil }
            let package =
                token.hasPrefix("pulumi:providers:")
                ? token.dropFirst("pulumi:providers:".count)
                : token.prefix { $0 != ":" }
            guard let pin = state.pluginPins[String(package)] else { return nil }
            if let resourceName, pin.resources.contains(resourceName) { return pin.alternate.version }
            return pin.primary.version
        }
    }
}
