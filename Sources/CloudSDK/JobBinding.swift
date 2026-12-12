/// A validated regional resource name. This value neither creates nor owns a client.
public struct JobBinding: Sendable, Equatable, Hashable {
    public let id: String
    public let project: String
    public let location: String
    public let name: String

    public init(id: String) throws {
        let parts = try ResourceName.parse(id, collections: ["projects", "locations", "jobs"])
        self.id = id
        project = parts[0]
        location = parts[1]
        name = parts[2]
    }

    public init(project: String, location: String, name: String) throws {
        try self.init(id: "projects/\(project)/locations/\(location)/jobs/\(name)")
    }

    public func executionName(_ name: String) throws -> String {
        try ResourceName.component(name)
        return "\(id)/executions/\(name)"
    }
}
