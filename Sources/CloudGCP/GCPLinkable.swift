import CloudCore

/// A resource that can grant a GCP runtime identity access to itself.
///
/// Google IAM is resource- and role-oriented, so GCP links create native IAM
/// members rather than translating through Swift Cloud's AWS inline-policy
/// representation.
public protocol GCPLinkable: LinkMetadataProvider {
    /// Creates or returns the IAM resources that authorize `serviceAccount`.
    func accessGrants(to serviceAccount: GCP.ServiceAccount) -> [any ResourceProvider]

    /// Whether `consumer` may depend on the access grants without forming a
    /// cycle through this resource.
    ///
    /// Grants reference this resource, so a consumer that this resource itself
    /// depends on, such as the Cloud Run service a queue delivers to, must not
    /// wait for them. Other consumers do, so they never start before they are
    /// authorized.
    func ordersConsumerAfterAccessGrants(_ consumer: Resource) -> Bool
}

public protocol GCPRoleProvider: EnvironmentProvider {
    var gcpResource: Resource { get }
    var gcpServiceAccount: GCP.ServiceAccount { get }
    var gcpContext: Context { get }
}

extension GCPLinkable {
    public func ordersConsumerAfterAccessGrants(_ consumer: Resource) -> Bool {
        true
    }
}

extension GCPRoleProvider {
    public var gcpContext: Context { gcpResource.context }

    @discardableResult
    public func link(_ linkable: any GCPLinkable) -> Self {
        let store = gcpResource.context.store
        let grants = linkable.accessGrants(to: gcpServiceAccount)
        if linkable.ordersConsumerAfterAccessGrants(gcpResource) {
            store.addDependencies(grants, to: gcpResource)
        }
        environment.merge(linkable.environmentVariables)
        store.track(linkable)
        return self
    }

    @discardableResult
    public func link(_ linkables: [any GCPLinkable]) -> Self {
        for linkable in linkables {
            link(linkable)
        }
        return self
    }

    @discardableResult
    public func link(_ linkables: any GCPLinkable...) -> Self {
        link(linkables)
    }
}

extension GCPLinkable {
    @discardableResult
    public func linkTo(_ provider: any GCPRoleProvider) -> Self {
        provider.link(self)
        return self
    }

    @discardableResult
    public func linkTo(_ providers: any GCPRoleProvider...) -> Self {
        for provider in providers {
            linkTo(provider)
        }
        return self
    }
}
