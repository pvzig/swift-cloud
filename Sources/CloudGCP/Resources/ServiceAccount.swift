import CloudCore

extension GCP {
    public struct ServiceAccount: GCPResourceProvider {
        public let resource: Resource

        /// The account ID, the part of the email address before `@`.
        public let accountID: String

        /// The project that owns the account.
        public let projectID: String

        /// The email address, known when the project is generated. Prefer
        /// ``email`` when a dependency on the account resource is wanted.
        var literalEmail: String {
            "\(accountID)@\(projectID).iam.gserviceaccount.com"
        }

        public var email: Output<String> {
            resource.output.keyPath("email")
        }

        public var member: Output<String> {
            "serviceAccount:\(email)"
        }

        public init(
            _ name: String,
            displayName: String? = nil,
            description: String? = nil,
            options: Resource.Options? = nil,
            context: Context = .current
        ) {
            let accountID = tokenize(context.gcpStage, name, maxLength: 30)
            precondition(
                (6...30).contains(accountID.count),
                "service account IDs must contain between 6 and 30 characters"
            )

            self.accountID = accountID
            self.projectID = GCP.projectID(options: options, context: context)
            resource = Resource(
                name: "\(name)-service-account",
                type: "gcp:serviceaccount:Account",
                properties: [
                    "project": projectID,
                    "accountId": accountID,
                    "displayName": displayName,
                    "description": description,
                ],
                options: options,
                context: context
            )
        }
    }
}

extension GCP.ServiceAccount {
    /// Returns the project-scoped IAM member for `role`, creating it once per
    /// identity and project.
    ///
    /// Google project IAM is a single read-modify-write policy document, so a role
    /// must be owned by exactly one resource. Callers that need the resource itself,
    /// for example to order a dependent resource behind the grant, should use this
    /// rather than declaring their own `gcp:projects:IAMMember`.
    ///
    /// - Parameter resource: The resource the role grants access to. The binding
    ///   is created in that resource's project, which may differ from the
    ///   account's own project. Defaults to the account's project.
    @discardableResult
    public func projectRole(_ role: GCP.IAMRole, on resource: Resource? = nil) -> Resource {
        let target = resource ?? self.resource
        return GCP.projectRoleGrant(
            role,
            member: member,
            bindingName: self.resource.chosenName,
            options: target.options,
            context: target.context
        )
    }

    /// Grants this identity a project-scoped role.
    @discardableResult
    public func grantProjectRole(_ role: GCP.IAMRole) -> Self {
        _ = projectRole(role)
        return self
    }

    /// Returns the IAM member granting `member` a role on this service account,
    /// creating it once per role and grantee.
    @discardableResult
    public func serviceAccountRole(
        _ role: GCP.IAMRole,
        to member: any Input<String>
    ) -> Resource {
        // The grantee is part of the name because the same role is routinely granted
        // on one service account to several identities; without it the grants share
        // a logical name and all but the last are dropped from the generated project.
        let bindingName = tokenize(
            resource.chosenName,
            tokenize(role.rawValue),
            digest(member),
            "service-account-role"
        )
        return GCP.sharedResource(
            name: bindingName,
            type: "gcp:serviceaccount:IAMMember",
            properties: [
                "serviceAccountId": resource.name,
                "role": role.rawValue,
                "member": member,
            ],
            options: GCP.derivedOptions(resource.options),
            context: resource.context
        )
    }

    /// Grants `member` a role on this service account.
    @discardableResult
    public func grantServiceAccountRole(
        _ role: GCP.IAMRole,
        to member: any Input<String>
    ) -> Self {
        _ = serviceAccountRole(role, to: member)
        return self
    }
}
