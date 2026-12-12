import CloudCore

extension GCP {
    /// Materializes the Google-managed service agent for an activated API.
    ///
    /// Only APIs with a primary service agent return an email and member. Cloud
    /// Storage and API Gateway, for example, do not; use
    /// ``GCP/storageServiceAgentMember(options:context:)`` for Cloud Storage.
    public struct ServiceIdentity: GCPResourceProvider {
        public let resource: Resource

        public var email: Output<String> {
            resource.output.keyPath("email")
        }

        public var member: Output<String> {
            resource.output.keyPath("member")
        }

        /// Returns the project's service agent for `api`, materializing it once.
        ///
        /// A service agent is a project-scoped resource, so components that need one
        /// share a single owner instead of each declaring a competing resource for
        /// the same underlying identity.
        public static func shared(
            _ api: API,
            options: Resource.Options? = nil,
            context: Context = .current
        ) -> Self {
            let name = "\(tokenize(api.rawValue))-service-identity"
            let resource = GCP.sharedResource(
                name: name,
                type: "gcp:projects:ServiceIdentity",
                properties: [
                    "project": GCP.projectID(options: options, context: context),
                    "service": api.rawValue,
                ],
                // The agent is shared by every component in the project, so it
                // takes only the provider from any one of them.
                options: GCP.derivedOptions(options),
                context: context
            )
            return .init(resource: resource)
        }

        private init(resource: Resource) {
            self.resource = resource
        }
    }
}
