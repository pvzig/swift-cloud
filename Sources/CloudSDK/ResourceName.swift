enum ResourceName {
    static func component(_ value: String) throws {
        guard !value.isEmpty, value != ".", value != "..", value != "-",
            !value.contains(where: { $0 == "*" || $0 == "/" || $0 == "\\" || $0 == "?" || $0 == "#" || $0.isWhitespace }
            ),
            !value.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
        else {
            throw BindingError.invalidResourceName(value)
        }
    }

    static func parse(_ id: String, collections: [String]) throws -> [String] {
        let parts = id.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == collections.count * 2 else {
            throw BindingError.invalidResourceName(id)
        }
        for (index, collection) in collections.enumerated() {
            guard parts[index * 2] == collection else {
                throw BindingError.invalidResourceName(id)
            }
            try component(parts[index * 2 + 1])
        }
        return collections.indices.map { parts[$0 * 2 + 1] }
    }
}
