public struct LinkProperties: Sendable {
    public let type: any Input<String>

    public let name: any Input<String>

    public let properties: [String: any Input<String>]

    public init(type: any Input<String>, name: any Input<String>, properties: [String: any Input<String>]) {
        self.type = type
        self.name = name
        self.properties = properties
    }

    func environmentKey(_ key: String) -> String {
        return Environment.key(from: "\(type) \(name) \(key)")
    }
}
