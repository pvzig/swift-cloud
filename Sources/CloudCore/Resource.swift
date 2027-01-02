import Crypto
import Foundation

public protocol ResourceProvider: Sendable {
    var resource: Resource { get }
}

/// Providers with extra defaults can restore their typed handle on a shared
/// resource. The factory captures configuration only, never the original handle.
package protocol RegisteredProvider: ResourceProvider {
    var bindProvider: @Sendable (Resource) -> any ResourceProvider { get }
}

public struct Resource: Sendable {
    /// The store owns declarations and edges. Only a handle handed to a
    /// caller owns the context, so a handle can safely outlive its builder.
    final class Declaration: Sendable {
        let chosenName: String
        let type: String
        let properties: AnyEncodable?
        let dependsOn: [Declaration]?
        let options: RegisteredOptions?
        let existingId: String?
        let maxNameLength: Int
        let internalName: String

        init(
            name: String, type: String, properties: AnyEncodable?, options: Options?,
            context: Context, dependsOn: [any ResourceProvider]?, existingId: String?, maxNameLength: Int
        ) {
            chosenName = name
            self.type = type
            let provider = options?.provider as? any ResourcePropertyProvider
            self.properties = provider?.resourceProperties(properties, in: context) ?? properties
            self.dependsOn = dependsOn?.map { $0.resource.declaration }
            self.options = options.map(RegisteredOptions.init)
            self.existingId = existingId
            self.maxNameLength = maxNameLength
            internalName = tokenize(context.stage, name, maxLength: maxNameLength)
        }

        var output: Output<Any> { .init(prefix: "", root: internalName, path: []) }

        func render(in store: Store) -> Pulumi.Project.Resource {
            let options = store.renderOptions(for: self)
            let version = store.references.pluginVersion(for: type, resourceName: internalName)
            var seen = Set<String>()
            let dependencies = ((options?.dependsOn ?? []) + (dependsOn ?? [])).filter {
                seen.insert($0.internalName).inserted
            }
            return .init(
                type: type,
                properties: properties,
                options: dependencies.isEmpty && options == nil && version == nil
                    ? nil
                    : .init(
                        dependsOn: dependencies.isEmpty ? nil : dependencies.map(\.output),
                        protect: options?.protect,
                        provider: options?.provider?.output,
                        version: version),
                get: existingId.map { .init(id: $0) }
            )
        }
    }

    struct RegisteredOptions: Sendable {
        var dependsOn: [Declaration]?
        var protect: Bool?
        var provider: Declaration?
        private let bindProvider: (@Sendable (Resource) -> any ResourceProvider)?

        init(_ options: Options = .init()) {
            dependsOn = options.dependsOn?.map { $0.resource.declaration }
            protect = options.protect
            provider = options.provider?.resource.declaration
            bindProvider = (options.provider as? any RegisteredProvider)?.bindProvider
        }

        func bound(to context: Context) -> Options {
            Options(
                dependsOn: dependsOn?.map { Resource($0, context: context) },
                protect: protect,
                provider: provider.map {
                    let resource = Resource($0, context: context)
                    return bindProvider?(resource) ?? resource
                }
            )
        }
    }

    let declaration: Declaration
    public let context: Context
    public var chosenName: String { declaration.chosenName }
    public var type: String { declaration.type }
    public var properties: AnyEncodable? { declaration.properties }
    public var existingId: String? { declaration.existingId }
    public var maxNameLength: Int { declaration.maxNameLength }
    var internalName: String { declaration.internalName }

    // Preserve the concrete provider on public handles for provider-specific
    // defaults. Stored dependency edges need only the declaration.
    private let originalOptions: Options?
    private let originalDependencies: [any ResourceProvider]?
    public var options: Options? { originalOptions ?? declaration.options?.bound(to: context) }
    public var dependsOn: [any ResourceProvider]? {
        originalDependencies ?? declaration.dependsOn?.map { Resource($0, context: context) }
    }

    init(_ declaration: Declaration, context: Context) {
        self.declaration = declaration
        self.context = context
        originalOptions = nil
        originalDependencies = nil
    }

    public init(
        name: String,
        type: String,
        properties: AnyEncodable?,
        options: Options?,
        context: Context,
        dependsOn: [any ResourceProvider]? = nil,
        existingId: String? = nil,
        maxNameLength: Int = 55
    ) {
        self.init(
            unregisteredName: name, type: type, properties: properties, options: options, context: context,
            dependsOn: dependsOn, existingId: existingId, maxNameLength: maxNameLength)
        context.store.track(self)
    }

    /// Registers one owner for repeated declarations of the same lookup or shared
    /// resource. A provider scope can identify equivalent regional providers for
    /// a project-wide resource. The first declaration supplies its properties.
    public static func shared(
        name: String,
        type: String,
        properties: AnyEncodable?,
        options: Options?,
        context: Context,
        dependsOn: [any ResourceProvider]? = nil,
        existingId: String? = nil,
        maxNameLength: Int = 55,
        providerScope: String? = nil
    ) -> Resource {
        let candidate = Resource(
            unregisteredName: name, type: type, properties: properties, options: options, context: context,
            dependsOn: dependsOn, existingId: existingId, maxNameLength: maxNameLength)
        let scope = providerScope ?? options?.provider?.output.description ?? ""
        return context.store.register(candidate, sharedScope: scope)
    }

    private init(
        unregisteredName name: String,
        type: String,
        properties: AnyEncodable?,
        options: Options?,
        context: Context,
        dependsOn: [any ResourceProvider]? = nil,
        existingId: String? = nil,
        maxNameLength: Int = 55
    ) {
        self.context = context
        self.originalOptions = options
        self.originalDependencies = dependsOn
        declaration = Declaration(
            name: name, type: type, properties: properties, options: options, context: context,
            dependsOn: dependsOn, existingId: existingId, maxNameLength: maxNameLength)
    }

    func pulumiProjectResources() -> Pulumi.Project.Resources {
        [internalName: pulumiDefinition]
    }

    var pulumiDefinition: Pulumi.Project.Resource { declaration.render(in: context.store) }
}

/// A custom provider that rewrites provider-owned resource defaults before
/// Swift Cloud serializes the Pulumi project.
public protocol ResourcePropertyProvider: ResourceProvider {
    func resourceProperties(_ properties: AnyEncodable?, in context: Context) -> AnyEncodable?
}

extension Resource {
    public static func lookup(
        type: String,
        id: String,
        options: Options? = nil,
        context: Context = .current
    ) -> Resource {
        .shared(
            name: "\(type):\(id)",
            type: type,
            properties: nil,
            options: options,
            context: context,
            existingId: id
        )
    }
}

extension Resource {
    public struct Options: Sendable {
        public var dependsOn: [any ResourceProvider]?
        public var protect: Bool?
        public var provider: (any ResourceProvider)?

        public init(
            dependsOn: [any ResourceProvider]? = nil,
            protect: Bool? = nil,
            provider: (any ResourceProvider)? = nil
        ) {
            self.dependsOn = dependsOn
            self.protect = protect
            self.provider = provider
        }
    }
}

extension Resource.Options {
    public static func protect(_ value: Bool? = true) -> Resource.Options {
        .init(protect: value)
    }

    public static func provider(_ provider: (any ResourceProvider)?) -> Resource.Options {
        .init(provider: provider)
    }

    public static func dependsOn(_ resources: [any ResourceProvider]?) -> Resource.Options {
        .init(dependsOn: resources)
    }

    public func protect(_ value: Bool? = true) -> Resource.Options {
        var copy = self
        copy.protect = value
        return copy
    }

    public func provider(_ provider: (any ResourceProvider)?) -> Resource.Options {
        var copy = self
        copy.provider = provider
        return copy
    }

    public func dependsOn(_ resources: [any ResourceProvider]?) -> Resource.Options {
        var copy = self
        copy.dependsOn = resources
        return copy
    }
}

extension Resource: ResourceProvider {
    public var resource: Resource { self }
}

extension ResourceProvider {
    public var output: Output<Any> {
        .init(prefix: "", root: resource.internalName, path: [])
    }

    public var id: Output<String> {
        output.keyPath("id")
    }

    public var name: Output<String> {
        output.keyPath("name")
    }
}

extension ResourceProvider {
    public static func JSON(_ input: String) -> AnyEncodable {
        guard let data = try? JSONSerialization.jsonObject(with: .init(input.utf8)) else {
            fatalError("Invalid JSON string: \(input)")
        }
        switch data {
        case let value as Sendable:
            return ["fn::toJSON": value]
        default:
            fatalError("Invalid JSON string: \(input)")
        }
    }

    public static func JSON(_ input: AnyEncodable) -> AnyEncodable {
        return ["fn::toJSON": input]
    }

    public static func JSON(_ input: [AnyEncodable]) -> AnyEncodable {
        return ["fn::toJSON": input]
    }
}
