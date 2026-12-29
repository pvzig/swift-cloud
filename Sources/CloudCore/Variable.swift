public protocol VariableProvider: Sendable {
    associatedtype Outputs

    var variable: Variable<Outputs> { get }

    var output: Output<Outputs> { get }

    func pulumiProjectVariables() -> Pulumi.Project.Variables
}

public struct Variable<Outputs>: Sendable {
    public let chosenName: String

    public let definition: AnyEncodable

    public let context: Context

    var internalName: String {
        tokenize(context.stage, chosenName)
    }

    public init(name: String, definition: AnyEncodable, context: Context = .current) {
        self.chosenName = name
        self.definition = definition
        self.context = context
        context.store.track(self)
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
        context: Context = .current
    ) -> Variable<Outputs> {
        .init(
            name: name,
            definition: [
                "fn::invoke": Invocation(function: function, arguments: AnyEncodable(arguments), store: context.store)
            ],
            context: context
        )
    }
}

/// Resolve the package version at render time, after all resources are known.
private struct Invocation: Encodable {
    let function: String
    let arguments: AnyEncodable
    let store: Store

    func encode(to encoder: Encoder) throws {
        var fields = ["function": AnyEncodable(function), "arguments": arguments]
        if let version = store.pluginVersion(for: function) {
            fields["options"] = ["version": version]
        }
        try fields.encode(to: encoder)
    }
}
