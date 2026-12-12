/// A validated canonical Google Cloud subscription name with no client or deployment dependencies.
public struct SubscriptionBinding: Sendable, Equatable, Hashable {
    public let id: String
    public let project: String
    public let name: String

    public init(id: String) throws {
        let parts = try ResourceName.parse(id, collections: ["projects", "subscriptions"])
        self.id = id
        project = parts[0]
        name = parts[1]
    }

    public init(project: String, name: String) throws {
        try self.init(id: "projects/\(project)/subscriptions/\(name)")
    }
}
