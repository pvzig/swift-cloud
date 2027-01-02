import CloudCore

extension Provider {
    public static func gcp(
        projectID: String,
        region: GCP.Region = .usCentral1,
        zone: String? = nil
    ) -> Self {
        .init(
            plugin: .gcp,
            settings: [
                "project": .plaintext(projectID),
                "region": .plaintext(region.rawValue),
                "zone": .plaintext(zone),
            ],
            // docker-build builds container images, random generates name suffixes
            // for resources whose names Google reserves after deletion, and str
            // normalizes DNS names that are only known at deployment time.
            dependencies: [.dockerBuild, .random, .str]
        )
    }
}

extension GCP {
    public struct Provider: ResourcePropertyProvider {
        public let resource: Resource
        public let projectID: String
        public let region: Region

        public init(
            _ name: String,
            projectID: String,
            region: Region = .usCentral1,
            zone: String? = nil,
            context: Context = .current
        ) {
            self.projectID = projectID
            self.region = region
            resource = Resource(
                name: name,
                type: "pulumi:providers:gcp",
                properties: [
                    "project": projectID,
                    "region": region.rawValue,
                    "zone": zone,
                ],
                options: nil,
                context: context
            )
        }

        private init(resource: Resource, projectID: String, region: Region) {
            self.resource = resource
            self.projectID = projectID
            self.region = region
        }

        public func resourceProperties(
            _ properties: AnyEncodable?,
            in _: Context
        ) -> AnyEncodable? {
            // Dictionary literals and `[String: AnyEncodable]` values both bridge
            // to `[String: Any?]`.
            guard var properties = properties?.value as? [String: Any?] else {
                return properties
            }
            rewriteProject(in: &properties)
            return AnyEncodable(properties)
        }

        private func rewriteProject(in properties: inout [String: Any?]) {
            if properties["project"] != nil {
                properties["project"] = projectID
            }
        }
    }
}

extension GCP.Provider: RegisteredProvider {
    package var bindProvider: @Sendable (Resource) -> any ResourceProvider {
        { [projectID, region] in GCP.Provider(resource: $0, projectID: projectID, region: region) }
    }
}
