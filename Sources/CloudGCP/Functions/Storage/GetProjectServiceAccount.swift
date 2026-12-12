import CloudCore

extension GCP {
    /// The IAM member of the project's Cloud Storage service agent.
    ///
    /// Cloud Storage has no primary service agent, so `gcp:projects:ServiceIdentity`
    /// returns no email for it. The storage API reports the agent instead, and
    /// looking it up also creates the agent if the project has not used it yet.
    public static func storageServiceAgentMember(
        options: Resource.Options? = nil,
        context: Context = .current
    ) -> Output<String> {
        let projectID = projectID(options: options, context: context)
        return Variable<Any>.invoke(
            name: "\(projectID)-storage-service-agent",
            function: "gcp:storage:getProjectServiceAccount",
            arguments: ["project": projectID],
            context: context
        ).output.keyPath("member")
    }
}
