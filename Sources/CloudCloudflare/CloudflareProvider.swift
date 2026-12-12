import CloudCore

extension Provider {
    public static func cloudflare(
        apiToken: String? = nil
    ) -> Self {
        return .init(
            plugin: .cloudflare,
            settings: [
                "apiToken": .secret(apiToken)
            ],
            dependencies: []
        )
    }
}

extension Cloudflare {
    public struct Provider: ResourceProvider {
        public let resource: Resource

        public init(
            _ name: String,
            apiToken: String? = nil,
            context: Context = .current
        ) {
            resource = Resource(
                name: name,
                type: "pulumi:providers:cloudflare",
                properties: [
                    "apiToken": context.store.projectSecret(apiToken, owner: "cloudflare:\(name)", property: "apiToken")
                ],
                options: nil,
                context: context
            )
        }
    }
}
