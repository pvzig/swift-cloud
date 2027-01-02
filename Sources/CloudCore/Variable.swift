public protocol VariableProvider: Sendable {
    associatedtype Outputs

    var variable: Variable<Outputs> { get }

    var output: Output<Outputs> { get }

    func pulumiProjectVariables() -> Pulumi.Project.Variables
}

extension VariableProvider {
    var registeredName: String { variable.chosenName }
}

/// A reusable definition has no stage or context. Each store registers the
/// same instance once, even if several components use its output.
package final class VariableDefinition: Sendable {
    let chosenName: String
    let value: AnyEncodable

    package init(name: String, value: AnyEncodable) {
        chosenName = name
        self.value = value
    }
}

public struct Variable<Outputs>: Sendable {
    public let chosenName: String

    public let definition: AnyEncodable

    public let context: Context

    var internalName: String {
        tokenize(context.stage, chosenName)
    }

    public init(name: String, definition: AnyEncodable, context: Context = .current) {
        self.init(VariableDefinition(name: name, value: definition), context: context)
    }

    package init(_ declaration: VariableDefinition, context: Context) {
        chosenName = declaration.chosenName
        definition = declaration.value
        self.context = context
        context.store.track(declaration, for: internalName)
    }
}

extension Variable: VariableProvider {
    public var variable: Variable { self }

    public var output: Output<Outputs> {
        .init(prefix: "", root: internalName, path: [])
    }

    public func pulumiProjectVariables() -> Pulumi.Project.Variables {
        return [
            internalName: definition
        ]
    }
}

extension Variable {
    public static func invoke(
        name: String,
        function: String,
        arguments: [String: Any] = [:],
        provider: (any ResourceProvider)? = nil,
        context: Context = .current
    ) -> Variable<Outputs> {
        .init(
            name: name,
            definition: [
                "fn::invoke": Invocation(
                    function: function, arguments: AnyEncodable(arguments),
                    provider: provider?.output, references: context.store.references)
            ],
            context: context
        )
    }
}

/// Resolve the package version at render time, after all resources are known.
private struct Invocation: Encodable {
    let function: String
    let arguments: AnyEncodable
    let provider: Output<Any>?
    let references: Store.References

    func encode(to encoder: Encoder) throws {
        var fields = ["function": AnyEncodable(function), "arguments": arguments]
        var options: [String: String] = [:]
        options["provider"] = provider?.description
        options["version"] = references.pluginVersion(for: function)
        if !options.isEmpty { fields["options"] = AnyEncodable(options) }
        try fields.encode(to: encoder)
    }
}
