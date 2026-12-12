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

extension Context {
    public var region: String {
        guard let project = project as? any AWSProject else {
            fatalError("Project definition does not conform to AWSProject")
        }
        return project.region
    }
}
