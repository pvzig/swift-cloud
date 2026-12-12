extension AWS {
    public struct ImageRepository: AWSResourceProvider {
        public let resource: Resource

        public var url: Output<String> {
            output.keyPath("repositoryUrl")
        }

        public init(
            _ name: String,
            forceDelete: Bool = true,
            options: Resource.Options? = nil,
            context: Context = .current
        ) {
            self.init(
                repository: Resource(
                    name: name,
                    type: "aws:ecr:Repository",
                    properties: [
                        "forceDelete": forceDelete
                    ],
                    options: options,
                    context: context
                ))
        }

        private init(repository: Resource) {
            resource = repository
            _ = Resource.shared(
                name: "\(repository.chosenName)-lifecycle-policy",
                type: "aws:ecr:LifecyclePolicy",
                properties: [
                    "repository": repository.name,
                    "policy": """
                    {
                        "rules": [{
                            "rulePriority": 1,
                            "description": "Expire untagged images older than 1 day",
                            "selection": {
                                "tagStatus": "untagged",
                                "countType": "sinceImagePushed",
                                "countUnit": "days",
                                "countNumber": 1
                            },
                            "action": {
                                "type": "expire"
                            }
                        }]
                    }
                    """,
                ],
                options: repository.options,
                context: repository.context
            )
        }
    }
}

extension AWS.ImageRepository {
    public static func shared(options: Resource.Options? = nil, context: Context = .current) -> Self {
        let suffix = options?.provider.map { $0.resource.chosenName } ?? ""
        return .init(
            repository: .shared(
                name: "shared-image-repository-\(suffix)",
                type: "aws:ecr:Repository",
                properties: ["forceDelete": true],
                options: .provider(options?.provider),
                context: context
            ))
    }
}
