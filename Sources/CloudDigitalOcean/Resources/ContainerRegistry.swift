import CloudCore

extension DigitalOcean {
    public struct ContainerRegistry: DigitalOceanResourceProvider {
        public let resource: Resource

        public var endpoint: Output<String> {
            resource.output.keyPath("endpoint")
        }

        public var hostname: Output<String> {
            resource.output.keyPath("serverUrl")
        }

        public var credentials: ContainerRegistryDockerCredentials {
            .init(registry: self)
        }

        public init(
            _ name: String,
            subscriptionTier: SubscriptionTier = .basic,
            region: Region = .nyc3,
            options: Resource.Options? = nil,
            context: Context = .current
        ) {
            self.resource = .init(
                name: name,
                type: "digitalocean:ContainerRegistry",
                properties: [
                    "subscriptionTierSlug": subscriptionTier.rawValue,
                    "region": region.rawValue,
                ],
                options: options,
                context: context
            )
        }
    }
}

extension DigitalOcean.ContainerRegistry {
    public enum SubscriptionTier: String {
        case starter
        case basic
        case professional
    }
}

extension DigitalOcean.ContainerRegistry {
    public static func shared(options: Resource.Options? = nil, context: Context = .current) -> Self {
        let suffix = options?.provider.map { $0.resource.chosenName } ?? ""
        return .init(
            resource: .shared(
                name: "shared-image-repository-\(suffix)",
                type: "digitalocean:ContainerRegistry",
                properties: [
                    "subscriptionTierSlug": SubscriptionTier.basic.rawValue,
                    "region": DigitalOcean.Region.nyc3.rawValue,
                ],
                options: .provider(options?.provider),
                context: context
            ))
    }

    private init(resource: Resource) {
        self.resource = resource
    }
}
