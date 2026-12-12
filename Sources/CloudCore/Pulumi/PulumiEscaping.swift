extension Pulumi {
    /// Escapes `value` so Pulumi YAML reads it literally, while keeping the
    /// `${...}` references that Swift Cloud produces when an output is
    /// interpolated into a string.
    ///
    /// Pulumi YAML interpolates `${...}` and collapses `$$` to `$` in every
    /// string. A command such as `echo ${HOME}` or an OpenAPI document containing
    /// `$ref` text would otherwise be rewritten or fail as an unknown reference.
    /// A `${...}` sequence is kept only when it refers to a resource or variable
    /// declared in `context`.
    public static func escapeLiteral(_ value: String, in context: Context) -> String {
        guard value.contains("$") else {
            return value
        }
        var result = ""
        var index = value.startIndex
        while index < value.endIndex {
            let character = value[index]
            let next = value.index(after: index)
            guard character == "$", next < value.endIndex else {
                result.append(character)
                index = next
                continue
            }
            switch value[next] {
            case "{":
                let bodyStart = value.index(after: next)
                if let close = value[bodyStart...].firstIndex(of: "}") {
                    let body = value[bodyStart..<close]
                    let root = body.prefix { $0 != "." && $0 != "[" }
                    result += context.store.declaresLogicalName(String(root)) ? "${\(body)}" : "$${\(body)}"
                    index = value.index(after: close)
                } else {
                    result += "$${"
                    index = bodyStart
                }
            case "$":
                result += "$$$$"
                index = value.index(after: next)
            default:
                result.append(character)
                index = next
            }
        }
        return result
    }
}

extension Store {
    /// Whether a resource or variable with this Pulumi logical name is declared.
    func declaresLogicalName(_ name: String) -> Bool {
        resources.contains { $0.internalName == name }
            || variables.contains { $0.pulumiProjectVariables().keys.contains(name) }
    }
}
