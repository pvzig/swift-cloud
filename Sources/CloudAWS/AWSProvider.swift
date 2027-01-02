import CloudCore

extension Provider {
    public static func aws(
        accessKey: String? = nil,
        secretKey: String? = nil,
        token: String? = nil,
        profile: String? = nil,
        region: String = "us-east-1"
    ) -> Self {
        .init(
            plugin: .aws,
            settings: [
                "accessKey": .secret(accessKey),
                "secretKey": .secret(secretKey),
                "token": .secret(token),
                "profile": .plaintext(profile),
                "region": .plaintext(region),
            ],
            dependencies: [.awsx]
        )
    }
}

extension AWS {
    public struct Provider: ResourceProvider {
        public let resource: Resource

        /// CloudFront and its certificates use us-east-1. Keep each explicit
        /// provider's credential references and profile in its own scope.
        static func cloudFront(for provider: (any ResourceProvider)?, in context: Context) -> Self {
            let source = provider?.resource
            if let source {
                precondition(
                    source.type == "pulumi:providers:aws" && source.context === context,
                    "A CDN requires an AWS provider in its own context.")
            }
            var properties = source?.properties?.value as? [String: Any?] ?? [:]
            properties["region"] = "us-east-1"
            let provider = Resource.shared(
                name: source.map { "cf-\($0.chosenName)" } ?? "cf",
                type: "pulumi:providers:aws", properties: AnyEncodable(properties),
                options: nil, context: context, dependsOn: source.map { [$0] },
                providerScope: source?.output.description ?? "cloudfront:us-east-1")
            return Self(resource: provider)
        }

        private init(resource: Resource) {
            self.resource = resource
        }

        public init(
            _ name: String,
            accessKey: String? = nil,
            secretKey: String? = nil,
            token: String? = nil,
            profile: String? = nil,
            region: String = "us-east-1",
            context: Context = .current
        ) {
            resource = Resource(
                name: name,
                type: "pulumi:providers:aws",
                properties: [
                    "accessKey": context.store.projectSecret(accessKey, owner: "aws:\(name)", property: "accessKey"),
                    "secretKey": context.store.projectSecret(secretKey, owner: "aws:\(name)", property: "secretKey"),
                    "token": context.store.projectSecret(token, owner: "aws:\(name)", property: "token"),
                    "profile": profile,
                    "region": region,
                ],
                options: nil,
                context: context
            )
        }
    }
}

extension AWS.Provider: RegisteredProvider {
    package var bindProvider: @Sendable (Resource) -> any ResourceProvider {
        { AWS.Provider(resource: $0) }
    }
}

extension Context {
    public var region: String {
        guard let project = project as? any AWSProject else {
            fatalError("Project definition does not conform to AWSProject")
        }
        return project.region
    }
}
