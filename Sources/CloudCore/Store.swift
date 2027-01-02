import Foundation
import Synchronization

/// Synchronous graph registration shared by the tasks building one project.
public final class Store: Sendable {
    public typealias Operation = @Sendable (Context) async throws -> Void

    fileprivate struct PluginPin: Sendable {
        let primary: Pulumi.Plugin
        let alternate: Pulumi.Plugin
        var resources: Set<String> = []
    }

    enum VariableError: Error, Equatable, CustomStringConvertible {
        case conflictingDefinitions(name: String, first: String, second: String)

        var description: String {
            switch self {
            case .conflictingDefinitions(let name, let first, let second):
                return "Variables '\(first)' and '\(second)' have different definitions for '\(name)'. "
                    + "Give them distinct names."
            }
        }
    }

    private struct State: Sendable {
        weak var context: Context?
        var resources: [String: Resource.Declaration] = [:]
        var resourceOrder: [String] = []
        var sharedScopes: [String: String] = [:]
        var options: [String: Resource.RegisteredOptions] = [:]
        var variables: [String: [VariableDefinition]] = [:]
        var builds: [Operation] = []
        var buildKeys: Set<String> = []
        var preparations: [Operation] = []
        var versionedProviders: [String: Resource.Declaration] = [:]
        var projectSecrets: [String: String] = [:]
        var outputs: [String: Output<String>] = [:]
        var links: [String: LinkProperties] = [:]

        // Called with the registry lock held. A project-scoped declaration
        // may share the first provider across equivalent regional providers.
        mutating func merge(
            _ additions: Resource.RegisteredOptions?, dependencies: [Resource.Declaration]? = nil,
            into resource: Resource.Declaration, includeProvider: Bool
        ) {
            let name = resource.internalName
            let extra = (additions?.dependsOn ?? []) + (dependencies ?? [])
            let provider = includeProvider ? additions?.provider : nil
            guard !extra.isEmpty || additions?.protect != nil || provider != nil else { return }
            var merged = options[name] ?? resource.options ?? .init()
            if !extra.isEmpty {
                merged.dependsOn = (merged.dependsOn ?? []) + extra
            }
            if let protect = additions?.protect {
                merged.protect = merged.protect == true || protect
            }
            if let provider {
                if let existing = merged.provider {
                    precondition(
                        existing.internalName == provider.internalName, "one logical resource cannot use two providers")
                }
                merged.provider = provider
            }
            options[name] = merged
        }
    }

    // Late encoders need logical names and plugin versions, without keeping
    // the project, providers, or the graph that owns those encoders alive.
    package final class References: Sendable {
        fileprivate let names = Mutex(Set<String>())
        fileprivate let pluginPins = Mutex([String: PluginPin]())

        func declares(_ name: String) -> Bool {
            names.withLock { $0.contains(name) }
        }

        func pluginVersion(for token: String, resourceName: String? = nil) -> String? {
            pluginPins.withLock { pins in
                guard !pins.isEmpty else { return nil }
                let package =
                    token.hasPrefix("pulumi:providers:")
                    ? token.dropFirst("pulumi:providers:".count)
                    : token.prefix { $0 != ":" }
                guard let pin = pins[String(package)] else { return nil }
                if let resourceName, pin.resources.contains(resourceName) { return pin.alternate.version }
                return pin.primary.version
            }
        }
    }

    package let references = References()
    private let state = Mutex(State())

    var resources: [Resource] {
        state.withLock { state in
            guard let context = state.context else { return [] }
            return state.resourceOrder.compactMap { name in
                state.resources[name].map { Resource($0, context: context) }
            }
        }
    }
    var variables: [String: [VariableDefinition]] { state.withLock { $0.variables } }
    var builds: [Operation] { state.withLock { $0.builds } }
    var preparations: [Operation] { state.withLock { $0.preparations } }
    var outputs: [String: Output<String>] { state.withLock { $0.outputs } }
    var links: [String: LinkProperties] { state.withLock { $0.links } }

    var projectSecrets: [String: String] { state.withLock { $0.projectSecrets } }

    /// Pulumi YAML cannot discover multiple versions of the same plugin reliably.
    /// Install both, even when the project uses only explicit provider resources.
    func pluginsToInstall(for providers: [Provider]) -> [Pulumi.Plugin] {
        let configured = providers.flatMap { [$0.plugin] + $0.dependencies }
        let pins = references.pluginPins.withLock { $0.values.sorted { $0.primary.name < $1.primary.name } }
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
        return resources.mapValues { $0.render(in: self) }
    }

    /// Looks up a declaration by its original name, including custom name limits.
    public func resource(type: String, chosenName: String) -> Resource? {
        state.withLock { state in
            guard let context = state.context else { return nil }
            let declaration = state.resources.values.first { $0.type == type && $0.chosenName == chosenName }
            return declaration.map { Resource($0, context: context) }
        }
    }

    public func track(_ resource: Resource) {
        _ = register(resource, sharedScope: nil)
    }

    /// Ordinary resources have one owner. Only explicit shared declarations with the
    /// same scope, type and chosen name can contribute to an existing logical name.
    func register(_ resource: Resource, sharedScope: String?) -> Resource {
        let name = resource.internalName
        return state.withLock { state in
            let declaration = resource.declaration
            state.context = resource.context
            if let existing = state.resources[name] {
                guard let sharedScope, state.sharedScopes[name] == sharedScope,
                    existing.chosenName == resource.chosenName, existing.type == resource.type,
                    existing.existingId == resource.existingId
                else {
                    preconditionFailure(
                        "Resources '\(existing.chosenName)' (\(existing.type)) and '\(resource.chosenName)' (\(resource.type)) both declare '\(name)'. Give them distinct logical names."
                    )
                }

                state.merge(
                    declaration.options, dependencies: declaration.dependsOn, into: existing, includeProvider: false)
                return Resource(existing, context: resource.context)
            }
            state.resourceOrder.append(name)
            state.resources[name] = declaration
            _ = references.names.withLock { $0.insert(name) }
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
        let additions = Resource.RegisteredOptions(options)
        state.withLock { state in
            precondition(
                state.resources[resource.internalName] != nil && resource.context.store === self, "untracked resource")
            state.merge(additions, into: resource.declaration, includeProvider: true)
        }
    }

    func renderOptions(for resource: Resource.Declaration) -> Resource.RegisteredOptions? {
        state.withLock { state in
            var options = state.options[resource.internalName] ?? resource.options
            if let provider = state.versionedProviders[resource.internalName] {
                options?.provider = provider
            }
            return options
        }
    }

    public func track(_ variable: any VariableProvider) {
        let chosenName = variable.registeredName
        for (name, value) in variable.pulumiProjectVariables() {
            track(VariableDefinition(name: chosenName, value: value), for: name)
        }
    }

    func track(_ definition: VariableDefinition, for name: String) {
        state.withLock { state in
            if state.variables[name]?.first === definition { return }
            _ = references.names.withLock { $0.insert(name) }
            state.variables[name, default: []].append(definition)
        }
    }

    /// Compare final encoded values outside the lock. Invokes resolve their
    /// package versions here, after all plugin pins have been registered.
    func pulumiVariables() throws -> Pulumi.Project.Variables {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var result: Pulumi.Project.Variables = [:]
        for (name, definitions) in variables {
            guard let first = definitions.first else { continue }
            if definitions.count > 1 {
                let expected = try encoder.encode(first.value)
                for other in definitions.dropFirst() where try encoder.encode(other.value) != expected {
                    throw VariableError.conflictingDefinitions(
                        name: name, first: first.chosenName, second: other.chosenName)
                }
            }
            result[name] = first.value
        }
        return result
    }

    public func track(_ link: any LinkMetadataProvider) {
        guard let properties = link.properties else { return }
        let key = "\(properties.type):\(properties.name)"
        state.withLock { $0.links[key] = properties }
    }

    @available(*, deprecated, message: "Environments are encoded directly by their resources.")
    public func track(_ environment: Environment) {}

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
        references.pluginPins.withLock { pins in
            let key = plugin.name
            if let pin = pins[key] {
                precondition(pin.alternate == plugin && pin.primary == primary)
            } else {
                pins[key] = PluginPin(primary: primary, alternate: plugin)
            }
            pins[key]?.resources.insert(resource.internalName)
            if let provider { pins[key]?.resources.insert(provider.internalName) }
        }
        if let provider {
            state.withLock { $0.versionedProviders[resource.internalName] = provider.declaration }
        }
    }
}
