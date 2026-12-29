import CloudCore

extension GCP {
    public struct Bucket: GCPComponent {
        public let bucket: Resource

        public var name: Output<String> {
            bucket.name
        }

        public var url: Output<String> {
            bucket.output.keyPath("url")
        }

        /// - Parameter softDeleteRetention: Leave nil for the service default.
        ///   Use 7 to 90 days in whole seconds, or zero to disable recovery of
        ///   newly deleted objects. Independent of versioning and forceDestroy.
        public init(
            _ name: String,
            location: Region? = nil,
            storageClass: StorageClass = .standard,
            versioningEnabled: Bool = false,
            publicReadAccess: Bool = false,
            forceDestroy: Bool? = nil,
            softDeleteRetention: Duration? = nil,
            options: Resource.Options? = nil,
            context: Context = .current
        ) {
            let projectID = GCP.projectID(options: options, context: context)
            let softDeletePolicy = softDeleteRetention.map { duration in
                let (seconds, attoseconds) = duration.components
                precondition(
                    attoseconds == 0 && (seconds == 0 || (604_800...7_776_000).contains(seconds)),
                    "softDeleteRetention must be zero or between 7 and 90 days in whole seconds"
                )
                return ["retentionDurationSeconds": seconds]
            }
            bucket = Resource(
                name: name,
                type: "gcp:storage:Bucket",
                properties: [
                    "project": projectID,
                    "name": GCP.bucketName(projectID, context.gcpStage, name),
                    "location": GCP.resolvedRegion(location, options: options, context: context).rawValue,
                    "storageClass": storageClass.rawValue,
                    "uniformBucketLevelAccess": true,
                    "publicAccessPrevention": publicReadAccess ? "inherited" : "enforced",
                    "versioning": ["enabled": versioningEnabled],
                    "softDeletePolicy": softDeletePolicy,
                    // Outside production, removing a stage deletes its objects too,
                    // matching AWS buckets; production buckets must be emptied first.
                    "forceDestroy": forceDestroy ?? !context.isProduction,
                ],
                options: options,
                context: context
            )

            if publicReadAccess {
                _ = GCP.sharedResource(
                    name: "\(name)-public-object-viewer",
                    type: "gcp:storage:BucketIAMMember",
                    properties: [
                        "bucket": bucket.name,
                        "role": GCP.IAMRole.storageObjectViewer.rawValue,
                        "member": "allUsers",
                    ],
                    options: GCP.derivedOptions(options),
                    context: context
                )
            }
        }
    }
}

extension GCP.Bucket {
    public enum StorageClass: String, Sendable {
        case standard = "STANDARD"
        case nearline = "NEARLINE"
        case coldline = "COLDLINE"
        case archive = "ARCHIVE"
    }

    @discardableResult
    public func allowObjectAccess(from serviceAccount: GCP.ServiceAccount) -> Self {
        _ = objectAccessGrant(for: serviceAccount)
        return self
    }

    private func objectAccessGrant(for serviceAccount: GCP.ServiceAccount) -> Resource {
        GCP.sharedResource(
            name: "\(bucket.chosenName)-object-user-\(serviceAccount.resource.chosenName)",
            type: "gcp:storage:BucketIAMMember",
            properties: [
                "bucket": name,
                "role": GCP.IAMRole.storageObjectUser.rawValue,
                "member": serviceAccount.member,
            ],
            options: GCP.derivedOptions(bucket.options),
            context: bucket.context
        )
    }
}

extension GCP.Bucket: GCPLinkable {
    public var properties: LinkProperties? {
        .init(
            type: "bucket",
            name: bucket.chosenName,
            properties: [
                "name": name,
                "url": url,
            ]
        )
    }

    public func accessGrants(to serviceAccount: GCP.ServiceAccount) -> [any ResourceProvider] {
        [objectAccessGrant(for: serviceAccount)]
    }
}
