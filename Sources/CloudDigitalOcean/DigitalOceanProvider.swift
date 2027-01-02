import CloudCore

extension Provider {
    public static func digitalocean(
        token: String? = nil
    ) -> Self {
        return .init(
            plugin: .digitalocean,
            settings: [
                "token": .secret(token)
            ],
            dependencies: []
        )
    }
}

extension DigitalOcean {
    public struct Provider: ResourceProvider {
        public let resource: Resource

        public let token: String?

        let tokenReference: String?

        private init(resource: Resource, token: String?, tokenReference: String?) {
            self.resource = resource
            self.token = token
            self.tokenReference = tokenReference
        }

        public init(
            _ name: String,
            token: String? = nil,
            context: Context = .current
        ) {
            self.token = token
            self.tokenReference = context.store.projectSecret(token, owner: "digitalocean:\(name)", property: "token")

            resource = Resource(
                name: name,
                type: "pulumi:providers:digitalocean",
                properties: [
                    "token": tokenReference
                ],
                options: nil,
                context: context
            )
        }
    }
}

extension DigitalOcean.Provider: RegisteredProvider {
    package var bindProvider: @Sendable (Resource) -> any ResourceProvider {
        { [token, tokenReference] in
            DigitalOcean.Provider(resource: $0, token: token, tokenReference: tokenReference)
        }
    }
}
