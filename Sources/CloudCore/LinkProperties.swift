public struct LinkProperties: Sendable {
    public let type: any Input<String>

    public let name: any Input<String>

    public let properties: [String: any Input<String>]

    public init(type: any Input<String>, name: any Input<String>, properties: [String: any Input<String>]) {
        self.type = type
        self.name = name
        self.properties = properties
    }

    func environmentKey(_ key: String, registeringIn keys: inout Set<String>) throws -> String {
        let environmentKey = Environment.key(from: "\(type) \(name) \(key)")
        guard keys.insert(environmentKey).inserted else {
            throw SDKResources.GenerationError.duplicateEnvironmentKey(environmentKey)
        }
        return environmentKey
    }

    func environmentVariables() throws -> [String: any Input<String>] {
        var keys = Set<String>()
        var variables: [String: any Input<String>] = [:]
        for (key, value) in properties {
            let name = try environmentKey(key, registeringIn: &keys)
            variables[name] = value
        }
        return variables
    }
}
