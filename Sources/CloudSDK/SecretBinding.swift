/// A validated canonical Google Cloud secret name with no client or deployment dependencies.
public struct SecretBinding: Sendable, Equatable, Hashable {
    public let id: String
    public let project: String
    public let name: String

    public init(id: String) throws {
        let parts = try ResourceName.parse(id, collections: ["projects", "secrets"])
        self.id = id
        project = parts[0]
        name = parts[1]
    }

    public init(project: String, name: String) throws {
        try self.init(id: "projects/\(project)/secrets/\(name)")
    }

    /// Accepts a numeric version or an alias such as `latest` without resolving it.
    public func versionName(_ version: String = "latest") throws -> String {
        try ResourceName.component(version)
        return "\(id)/versions/\(version)"
    }
}
