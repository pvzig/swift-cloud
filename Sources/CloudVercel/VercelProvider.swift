import CloudCore

extension Provider {
    public static func vercel(
        apiToken: String? = nil,
        team: String? = nil
    ) -> Self {
        return .init(
            plugin: .vercel,
            settings: [
                "apiToken": .secret(apiToken),
                "team": .plaintext(team),
            ],
            dependencies: []
        )
    }
}

extension Vercel {
    public struct Provider: ResourceProvider {
        public let resource: Resource

        public init(
            _ name: String,
            apiToken: String? = nil,
            team: String? = nil,
            context: Context = .current
        ) {
            resource = Resource(
                name: name,
                type: "pulumi:providers:vercel",
                properties: [
                    "apiToken": context.store.projectSecret(apiToken, owner: "vercel:\(name)", property: "apiToken"),
                    "team": team,
                ],
                options: nil,
                context: context
            )
        }
    }
}
