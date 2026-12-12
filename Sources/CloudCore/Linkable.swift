/// A link that supplies an AWS IAM policy to a role-bearing workload.
public protocol Linkable: LinkMetadataProvider {
    var effect: String { get }

    var actions: [String] { get }

    associatedtype ResourceType: Input<String>
    var resources: [ResourceType] { get }
}

extension Linkable {
    public var effect: String {
        "Allow"
    }

    public var actions: [String] {
        ["*"]
    }
}

extension Linkable {
    public var policy: AnyEncodable {
        return Resource.JSON([
            "Version": "2012-10-17",
            "Statement": [
                "Effect": effect,
                "Action": actions,
                "Resource": resources,
            ],
        ])
    }
}

public protocol RoleProvider {
    associatedtype RoleType: ResourceProvider

    var name: Output<String> { get }

    var role: RoleType { get }
}

extension RoleProvider {
    @discardableResult
    public func link(_ linkable: any Linkable) -> Self {
        // A subscription may link its source before a caller explicitly links
        // it again. Match the grant as well as its name so two different custom
        // policies with the same name cannot silently select the first policy.
        let grantIdentity = [
            [role.resource.options?.provider?.output.description ?? "", role.id.description, linkable.effect],
            linkable.actions.sorted(),
            linkable.resources.map(\.description).sorted(),
        ]
        _ = Resource.shared(
            name: "\(name)-\(linkable.name)-role-policy",
            type: "aws:iam:RolePolicy",
            properties: [
                "role": role.id,
                "policy": linkable.policy,
            ],
            options: role.resource.options,
            context: role.resource.context,
            providerScope: String(reflecting: grantIdentity)
        )

        if let self = self as? EnvironmentProvider {
            self.environment.merge(linkable.environmentVariables)
        }

        role.resource.context.store.track(linkable)

        return self
    }

    @discardableResult
    public func link(_ linkables: [any Linkable]) -> Self {
        for linkable in linkables {
            link(linkable)
        }
        return self
    }

    @discardableResult
    public func link(_ linkables: any Linkable...) -> Self {
        return link(linkables)
    }
}

extension Linkable {
    @discardableResult
    public func linkTo(_ provider: any RoleProvider) -> Self {
        provider.link(self)
        return self
    }

    @discardableResult
    public func linkTo(_ providers: [any RoleProvider]) -> Self {
        for provider in providers {
            linkTo(provider)
        }
        return self
    }

    @discardableResult
    public func linkTo(_ providers: any RoleProvider...) -> Self {
        return linkTo(providers)
    }
}
