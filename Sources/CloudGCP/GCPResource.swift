import CloudCore

public protocol GCPResourceProvider: ResourceProvider {}

extension Resource: GCPResourceProvider {}

extension Resource {
    var gcpProjectID: String {
        GCP.projectID(options: options, context: context)
    }
}

extension GCP {
    /// The project a resource with `options` is created in.
    ///
    /// A `GCP.Provider` determines the project. Only when there is none does
    /// this read the project definition, so components used from a project that
    /// is not a `GCPProject` work as long as they are given a provider.
    static func projectID(options: Resource.Options?, context: Context) -> String {
        (options?.provider as? GCP.Provider)?.projectID ?? context.gcpProjectID
    }

    static func resolvedRegion(
        _ explicitRegion: Region?,
        options: Resource.Options?,
        context: Context
    ) -> Region {
        explicitRegion
            ?? (options?.provider as? GCP.Provider)?.region
            ?? context.gcpRegion
    }

    /// Options for a resource derived from one declared with `options`, such as
    /// an IAM grant. It is created through the same provider but never inherits
    /// `protect` or `dependsOn`: a protected service must still be able to drop
    /// a public-access binding, and ordering edges belong to the declared
    /// resource rather than to grants that other resources may share.
    static func derivedOptions(_ options: Resource.Options?) -> Resource.Options? {
        options?.provider.map { Resource.Options(provider: $0) }
    }

    /// Returns a previously declared logical resource or creates its single owner.
    ///
    /// Logical resources are scoped by project, so declarations that reach the
    /// same project through different `GCP.Provider` values, for example one per
    /// region, share one owner and its provider.
    static func sharedResource(
        name: String,
        type: String,
        properties: AnyEncodable?,
        options: Resource.Options?,
        context: Context,
        dependsOn: [any ResourceProvider]? = nil
    ) -> Resource {
        let scopedName: String
        if let provider = options?.provider as? GCP.Provider,
            provider.projectID != (context.project as? any GCPProject)?.projectID
        {
            scopedName = "\(name)-\(digest(provider.projectID))"
        } else {
            scopedName = name
        }
        return Resource.shared(
            name: scopedName,
            type: type,
            properties: properties,
            options: options,
            context: context,
            dependsOn: dependsOn,
            providerScope: projectID(options: options, context: context)
        )
    }

    /// Returns the project-level IAM member granting `role` to `member`,
    /// creating it once per member, role, project, and optional resource name.
    ///
    /// Google project IAM is a single read-modify-write policy document, so every
    /// project-level binding goes through this one owner and naming scheme.
    /// `options` selects the project, which is the project of the resource the
    /// role grants access to rather than the project of the member.
    static func projectRoleGrant(
        _ role: IAMRole,
        member: any Input<String>,
        bindingName: String,
        restrictedTo resourceName: String? = nil,
        options: Resource.Options?,
        context: Context
    ) -> Resource {
        var name = "\(bindingName)-\(tokenize(role.rawValue))-project-role"
        var properties: [String: AnyEncodable] = [
            "project": AnyEncodable(projectID(options: options, context: context)),
            "role": AnyEncodable(role.rawValue),
            "member": AnyEncodable(member),
        ]
        if let resourceName {
            let conditionID = "resource-\(digest(resourceName))"
            name += "-\(conditionID)"
            properties["condition"] = [
                "title": conditionID,
                "expression": "resource.name == \"\(resourceName)\"",
            ]
        }
        return sharedResource(
            name: name,
            type: "gcp:projects:IAMMember",
            properties: AnyEncodable(properties),
            options: derivedOptions(options),
            context: context
        )
    }

    /// Escapes user text so Pulumi YAML passes it through verbatim, keeping
    /// references produced by interpolating outputs. See ``Pulumi/escapeLiteral(_:in:)``.
    static func literal(_ value: String, context: Context) -> String {
        Pulumi.escapeLiteral(value, in: context)
    }

    static func literal(_ value: any Input<String>, context: Context) -> any Input<String> {
        literal(value, references: context.store.references)
    }

    static func literal(_ value: any Input<String>, references: Store.References) -> any Input<String> {
        if let string = value as? String {
            return Pulumi.escapeLiteral(string, in: references)
        }
        // An interpolated output is text with embedded references; a direct
        // output reference has a root and is left as is.
        if let output = value as? Output<String>, output.root.isEmpty {
            return Output<String>(prefix: Pulumi.escapeLiteral(output.prefix, in: references), root: "", path: [])
        }
        return value
    }

    static func literal(_ values: [String], context: Context) -> [String] {
        values.map { literal($0, context: context) }
    }

    /// Returns `base` followed by a random suffix that is generated once per
    /// stage and regenerated only when one of `keepers` changes.
    ///
    /// Some Google APIs reserve a deleted resource's name for days, so a fixed
    /// name cannot be reused when a stage is removed and redeployed, or when the
    /// resource is replaced. The suffix does not follow a replacement by itself:
    /// `keepers` must hold every input whose change replaces the resource, or
    /// the replacement is created under the reserved name and fails. An input
    /// that can change in place must not be a keeper, because a new suffix
    /// renames, and therefore replaces, the resource.
    ///
    /// `base` must leave room for the seven-character suffix.
    static func uniqueName(
        _ base: String,
        resourceName: String,
        keepers: [String: any Input<String>] = [:],
        context: Context
    ) -> Output<String> {
        let suffix = Resource(
            name: "\(resourceName)-name-suffix",
            type: "random:RandomId",
            properties: [
                "byteLength": 3,
                "keepers": AnyEncodable(keepers.mapValues(AnyEncodable.init)),
            ],
            options: nil,
            context: context
        )
        return "\(base)-\(suffix.output.keyPath("hex") as Output<String>)"
    }

    /// Whether `input` refers to an output of `resource`, which means a resource
    /// using `input` depends on `resource`.
    static func references(_ input: any Input<String>, _ resource: Resource) -> Bool {
        let root = String(resource.output.description.dropLast())
        let description = input.description
        return [".", "}", "["].contains { description.contains(root + $0) }
    }
}
