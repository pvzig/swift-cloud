import CloudCore

extension GCP {
    public struct DNS: DNSProvider {
        public let zone: Resource
        public let zoneName: String

        public init(
            _ name: String,
            zoneName: String,
            options: Resource.Options? = nil,
            context: Context = .current
        ) {
            self.zoneName = zoneName
            let projectID = GCP.projectID(options: options, context: context)
            zone = Resource.shared(
                name: name,
                type: "gcp:dns:ManagedZone",
                properties: nil,
                options: options,
                context: context,
                existingId: "projects/\(projectID)/managedZones/\(name)",
                providerScope: projectID
            )
        }

        public func createRecord(
            type: DNSRecordType,
            name: any Input<String>,
            target: any Input<String>,
            ttl: Duration
        ) -> DNSProviderRecord {
            DNSRecord(
                zone: self,
                type: type,
                name: name,
                ttl: ttl,
                // Cloud DNS requires hostnames in record data to be fully qualified.
                records: [type.hasHostnameData ? fullyQualified(target, type: type) : target],
                options: zone.options,
                context: zone.context
            )
        }

        private func fullyQualified(_ hostname: any Input<String>, type: DNSRecordType) -> any Input<String> {
            if let literal = hostname as? String {
                return literal.hasSuffix(".") ? literal : "\(literal)."
            }
            let trimmed = Strings.trimSuffix(
                hostname,
                suffix: ".",
                name: "\(zone.chosenName)-\(digest(hostname, type))-record-target",
                context: zone.context
            ).result
            return "\(trimmed)." as Output<String>
        }

        public func createAlias(
            name: any Input<String>,
            target: any Input<String>,
            ttl: Duration
        ) -> DNSProviderRecord {
            createRecord(type: .cname, name: name, target: target, ttl: ttl)
        }
    }
}

extension DNSRecordType {
    /// Whether record data for this type is a single hostname.
    fileprivate var hasHostnameData: Bool {
        switch self {
        case .cname, .ns, .ptr:
            true
        default:
            false
        }
    }
}

extension DNSProvider where Self == GCP.DNS {
    public static func gcp(
        _ name: String,
        zoneName: String,
        options: Resource.Options? = nil,
        context: Context = .current
    ) -> Self {
        .init(
            name,
            zoneName: zoneName,
            options: options,
            context: context
        )
    }
}
