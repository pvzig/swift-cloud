import CloudCore

extension GCP {
    /// Owns activation of one Google API for the configured project.
    ///
    /// Declare each API once per project. Google API activation is a shared,
    /// project-scoped resource, so individual components deliberately do not
    /// create their own competing `ProjectService` resources.
    public struct ProjectService: GCPResourceProvider {
        public let resource: Resource

        /// Removing the stack leaves the API enabled, because other stacks and
        /// resources in the project may depend on it.
        public init(
            _ api: API,
            options: Resource.Options? = nil,
            context: Context = .current
        ) {
            resource = GCP.sharedResource(
                name: "\(tokenize(api.rawValue))-api",
                type: "gcp:projects:Service",
                properties: [
                    "project": GCP.projectID(options: options, context: context),
                    "service": api.rawValue,
                    "disableOnDestroy": false,
                ],
                options: options,
                context: context
            )
        }
    }
}
