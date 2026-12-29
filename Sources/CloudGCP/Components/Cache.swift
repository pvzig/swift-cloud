import CloudCore

extension GCP {
    public struct Cache: GCPComponent {
        public let cache: Resource

        /// JSON array of Memorystore CA records when TLS is enabled. Trust
        /// every record's PEM-encoded `cert` during certificate rotation.
        public let serverCACertificatesJSON: Output<String>?

        public var name: Output<String> {
            cache.name
        }

        public var hostname: Output<String> {
            cache.output.keyPath("host")
        }

        public var port: Output<String> {
            "\(cache.output.keyPath("port") as Output<Int>)"
        }

        public var url: Output<String> {
            let scheme = serverCACertificatesJSON == nil ? "redis" : "rediss"
            return "\(scheme)://\(hostname):\(port)"
        }

        public init(
            _ name: String,
            vpc: VPC,
            location: Region? = nil,
            tier: Tier = .basic,
            memorySizeGB: Int = 1,
            redisVersion: String = "REDIS_7_2",
            tlsEnabled: Bool = false,
            options: Resource.Options? = nil,
            context: Context = .current
        ) {
            precondition(memorySizeGB >= 1, "memorySizeGB must be at least one")

            cache = Resource(
                name: name,
                type: "gcp:redis:Instance",
                properties: [
                    "project": GCP.projectID(options: options, context: context),
                    "name": tokenize(context.gcpStage, name, maxLength: 40),
                    "region": GCP.resolvedRegion(location, options: options, context: context).rawValue,
                    "tier": tier.rawValue,
                    "memorySizeGb": memorySizeGB,
                    "redisVersion": redisVersion,
                    "authorizedNetwork": vpc.network.id,
                    "connectMode": "PRIVATE_SERVICE_ACCESS",
                    "reservedIpRange": vpc.privateAddress.name,
                    "authEnabled": false,
                    "transitEncryptionMode": tlsEnabled ? "SERVER_AUTHENTICATION" : "DISABLED",
                ],
                options: options,
                context: context,
                dependsOn: [vpc.privateServiceConnection]
            )
            // The list can contain multiple active CAs. Keep it intact instead
            // of pinning a single certificate or hard-coding the TLS port.
            serverCACertificatesJSON =
                tlsEnabled
                ? Variable<String>(
                    name: "\(name)-redis-server-ca-certs",
                    definition: ["fn::toJSON": cache.output.keyPath("serverCaCerts")],
                    context: context
                ).output
                : nil
        }
    }
}

extension GCP.Cache {
    public enum Tier: String, Sendable {
        case basic = "BASIC"
        case highAvailability = "STANDARD_HA"
    }
}

extension GCP.Cache: GCPLinkable {
    public var properties: LinkProperties? {
        var properties: [String: any Input<String>] = [
            "hostname": hostname,
            "port": port,
            "url": url,
        ]
        properties["server_ca_certs"] = serverCACertificatesJSON
        return .init(type: "cache", name: cache.chosenName, properties: properties)
    }

    public func accessGrants(to serviceAccount: GCP.ServiceAccount) -> [any ResourceProvider] {
        []
    }
}
