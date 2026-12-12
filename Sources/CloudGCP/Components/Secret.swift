import CloudCore

extension GCP {
    /// Secret Manager metadata and IAM access.
    ///
    /// Secret payload versions are intentionally managed outside Swift Cloud
    /// until the framework can represent encrypted inputs without writing
    /// plaintext into generated Pulumi YAML.
    public struct Secret: GCPComponent {
        public let secret: Resource

        public var name: Output<String> {
            secret.name
        }

        /// Canonical Secret Manager resource identifier.
        public var id: Output<String> {
            "projects/\(secret.gcpProjectID)/secrets/\(secretID)"
        }

        public var secretID: Output<String> {
            secret.output.keyPath("secretId")
        }

        public init(
            _ name: String,
            deletionProtection: Bool? = nil,
            options: Resource.Options? = nil,
            context: Context = .current
        ) {
            secret = Resource(
                name: name,
                type: "gcp:secretmanager:Secret",
                properties: [
                    "project": GCP.projectID(options: options, context: context),
                    "secretId": tokenize(context.gcpStage, name, maxLength: 255),
                    "replication": ["auto": [:] as [String: String]],
                    "deletionProtection": deletionProtection ?? context.isProduction,
                ],
                options: options,
                context: context
            )
        }
    }
}

extension GCP.Secret {
    @discardableResult
    public func allowAccess(from serviceAccount: GCP.ServiceAccount) -> Self {
        _ = accessGrant(for: serviceAccount)
        return self
    }

    private func accessGrant(for serviceAccount: GCP.ServiceAccount) -> Resource {
        GCP.sharedResource(
            name: "\(secret.chosenName)-accessor-\(serviceAccount.resource.chosenName)",
            type: "gcp:secretmanager:SecretIamMember",
            properties: [
                "project": secret.gcpProjectID,
                "secretId": secretID,
                "role": GCP.IAMRole.secretAccessor.rawValue,
                "member": serviceAccount.member,
            ],
            options: GCP.derivedOptions(secret.options),
            context: secret.context
        )
    }
}

extension GCP.Secret: GCPLinkable {
    public var properties: LinkProperties? {
        .init(
            type: "secret",
            name: secret.chosenName,
            properties: [
                "name": secretID,
                "id": id,
                "project": secret.gcpProjectID,
            ]
        )
    }

    public func accessGrants(to serviceAccount: GCP.ServiceAccount) -> [any ResourceProvider] {
        [accessGrant(for: serviceAccount)]
    }
}
