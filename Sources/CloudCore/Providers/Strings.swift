public enum Strings {
    // Slugifying the arguments loses punctuation and array boundaries. Include
    // the operation and length-prefix each operand before making a stable name.
    private static func name(_ operation: String, _ operands: [String]) -> String {
        let identity = operands.map { "\($0.utf8.count):\($0)" }.joined()
        return "\(operation)-\(digest(identity, length: 32))"
    }

    public static func split(
        _ input: any Input<String>,
        pattern: any Input<String>
    ) -> Output<[String]> {
        Variable<[String]>(
            name: name("split", [pattern.description, input.description]),
            definition: ["fn::split": [pattern, input]]
        ).output
    }

    public static func select(
        _ input: [any Input<String>],
        index: Int
    ) -> Output<String> {
        Variable<String>(
            name: name("select-list", [String(index)] + input.map(\.description)),
            definition: ["fn::select": [index, input]]
        ).output
    }

    public static func select(
        _ input: Output<[String]>,
        index: Int
    ) -> Output<String> {
        Variable<String>(
            name: name("select", [String(index), input.description]),
            definition: ["fn::select": [index, input]]
        ).output
    }

    public static func joined(
        _ input: [any Input<String>],
        separator: any Input<String>
    ) -> Output<String> {
        Variable<String>(
            name: name("join-list", [separator.description] + input.map(\.description)),
            definition: ["fn::join": [separator, input]]
        ).output
    }

    public static func joined(
        _ input: Output<[String]>,
        separator: any Input<String>
    ) -> Output<String> {
        Variable<String>(
            name: name("join", [separator.description, input.description]),
            definition: ["fn::join": [separator, input]]
        ).output
    }
}

extension Strings {
    public struct Replacement {
        public let result: String
    }

    public static func replace(
        _ input: any Input<String>,
        pattern: any Input<String>,
        with value: any Input<String>
    ) -> Output<Replacement> {
        replacement("replace", function: "str:replace", input: input, pattern: pattern, value: value)
    }

    public struct RegexReplacement {
        public let result: String
    }

    public static func regexReplace(
        _ input: any Input<String>,
        pattern: any Input<String>,
        with value: any Input<String>
    ) -> Output<Replacement> {
        replacement("regex-replace", function: "str:regexp:replace", input: input, pattern: pattern, value: value)
    }

    private static func replacement(
        _ operation: String, function: String, input: any Input<String>, pattern: any Input<String>,
        value: any Input<String>
    ) -> Output<Replacement> {
        Variable<Replacement>.invoke(
            name: name(operation, [input.description, pattern.description, value.description]),
            function: function,
            arguments: ["old": pattern, "new": value, "string": input]
        ).output
    }
}

extension Strings {
    public struct Trimmed {
        public let result: String
    }

    public static func trimPrefix(
        _ input: any Input<String>,
        prefix: any Input<String>
    ) -> Output<Trimmed> {
        Variable<Trimmed>.invoke(
            name: name("trim-prefix", [input.description, prefix.description]),
            function: "str:trimPrefix",
            arguments: ["prefix": prefix, "string": input]
        ).output
    }

    public static func trimSuffix(
        _ input: any Input<String>,
        suffix: any Input<String>,
        name: String? = nil,
        context: Context = .current
    ) -> Output<Trimmed> {
        Variable<Trimmed>.invoke(
            name: name ?? Self.name("trim-suffix", [input.description, suffix.description]),
            function: "str:trimSuffix",
            arguments: ["suffix": suffix, "string": input],
            context: context
        ).output
    }
}
