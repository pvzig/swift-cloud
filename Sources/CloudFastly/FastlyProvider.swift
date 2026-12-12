import CloudCore

extension Provider {
    public static func fastly(
        apiKey: String? = nil
    ) -> Self {
        return .init(
            plugin: .fastly,
            settings: [
                "apiKey": .secret(apiKey)
            ],
            dependencies: []
        )
    }
}

extension Fastly {
    public struct Provider: ResourceProvider {
        public let resource: Resource

        public init(
            _ name: String,
            apiKey: String? = nil,
            context: Context = .current
        ) {
            resource = Resource(
                name: name,
                type: "pulumi:providers:fastly",
                properties: [
                    "apiKey": context.store.projectSecret(apiKey, owner: "fastly:\(name)", property: "apiKey")
                ],
                options: nil,
                context: context
            )
        }
    }
}
