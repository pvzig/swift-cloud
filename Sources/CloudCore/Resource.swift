import Crypto
import Foundation

public protocol ResourceProvider: Sendable {
    var resource: Resource { get }
}

public struct Resource: Sendable {
    public let chosenName: String
    public let type: String
    public let context: Context
    public let properties: AnyEncodable?
    public let dependsOn: [any ResourceProvider]?
    public let options: Options?
    public let existingId: String?
    public let maxNameLength: Int

    /// The Pulumi logical name. Computed once because every output reference
    /// and dependency edge renders it.
    let internalName: String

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
        self.chosenName = name
        self.type = type
        self.context = context
        let propertyProvider = options?.provider as? any ResourcePropertyProvider
        self.properties = propertyProvider?.resourceProperties(properties, in: context) ?? properties
        self.dependsOn = dependsOn
        self.options = options
        self.existingId = existingId
        self.maxNameLength = maxNameLength
        self.internalName = tokenize(context.stage, name, maxLength: maxNameLength)
    }

    func pulumiProjectResources() -> Pulumi.Project.Resources {
        [internalName: pulumiDefinition]
    }

    var pulumiDefinition: Pulumi.Project.Resource {
        let options = context.store.renderOptions(for: self)
        let version = context.store.pluginVersion(for: type, resourceName: internalName)
        var dependencyNames = Set<String>()
        let dependencies = ((options?.dependsOn ?? []) + (dependsOn ?? [])).filter {
            dependencyNames.insert($0.resource.internalName).inserted
        }
        return .init(
            type: type,
            properties: properties,
            options: dependencies.isEmpty && options == nil && version == nil
                ? nil
                : .init(
                    dependsOn: dependencies.isEmpty ? nil : dependencies.map { $0.output },
                    protect: options?.protect,
                    provider: options?.provider?.output,
                    version: version),
            get: existingId.map { .init(id: $0) }
        )
    }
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
