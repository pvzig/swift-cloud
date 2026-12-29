import CloudCore

extension GCP {
    /// A Cloud SQL instance and one logical database.
    ///
    /// Passwordless IAM users can be linked to the database. Password-bearing
    /// users remain outside this component because Swift Cloud does not expose
    /// a secret input primitive suitable for generated Pulumi YAML.
    public struct SQLDatabase: GCPComponent {
        public let engine: Engine
        public let instance: Resource
        public let database: Resource
        public let readReplicas: [Resource]
        public let databaseName: String
        public let iamAuthenticationEnabled: Bool

        public var name: Output<String> {
            database.name
        }

        public var connectionName: Output<String> {
            instance.output.keyPath("connectionName")
        }

        public var port: Int {
            engine.port
        }

        public init(
            _ name: String,
            engine: Engine = .postgres16,
            databaseName: String? = nil,
            location: Region? = nil,
            tier: String = "db-custom-1-3840",
            edition: Edition = .enterprise,
            backupsEnabled: Bool = true,
            pointInTimeRecoveryEnabled: Bool = true,
            availability: Availability = .zonal,
            iamAuthenticationEnabled: Bool = true,
            vpc: VPC? = nil,
            publicIPv4: Bool? = nil,
            sslMode: SSLMode? = nil,
            readReplicaCount: Int = 0,
            deletionProtection: Bool? = nil,
            options: Resource.Options? = nil,
            context: Context = .current
        ) {
            precondition(readReplicaCount >= 0, "readReplicaCount must not be negative")
            precondition(
                publicIPv4 != false || vpc != nil,
                "disabling public IPv4 requires a VPC for private connectivity"
            )
            precondition(
                availability != .regional || backupsEnabled,
                "regional Cloud SQL instances require backups"
            )
            precondition(
                availability != .regional || engine.isMySQL == false || pointInTimeRecoveryEnabled,
                "regional MySQL instances require pointInTimeRecoveryEnabled for binary logging"
            )
            precondition(
                readReplicaCount == 0 || backupsEnabled,
                "read replicas require backups"
            )
            // MySQL replication is driven by the binary log, which this component
            // only enables alongside point-in-time recovery.
            precondition(
                readReplicaCount == 0 || engine.isMySQL == false || pointInTimeRecoveryEnabled,
                "MySQL read replicas require pointInTimeRecoveryEnabled so binary logging is on"
            )
            self.engine = engine
            self.databaseName = databaseName ?? tokenize(context.gcpStage, "app", maxLength: 63)
            self.iamAuthenticationEnabled = iamAuthenticationEnabled
            let ipv4Enabled = publicIPv4 ?? (vpc == nil)
            let privateDependencies: [any ResourceProvider] =
                vpc.map { [$0.privateServiceConnection] } ?? []
            let projectID = GCP.projectID(options: options, context: context)
            let region = GCP.resolvedRegion(location, options: options, context: context).rawValue

            /// Settings shared by the primary and its read replicas.
            func settings(primary: Bool) -> AnyEncodable {
                var settings: [String: AnyEncodable] = [
                    "tier": AnyEncodable(tier),
                    "edition": AnyEncodable(edition.rawValue),
                    "databaseFlags": AnyEncodable(
                        iamAuthenticationEnabled
                            ? [["name": engine.iamAuthenticationFlag, "value": "on"]]
                            : nil
                    ),
                    "ipConfiguration": [
                        "ipv4Enabled": ipv4Enabled,
                        "privateNetwork": AnyEncodable(vpc?.network.id),
                        "enablePrivatePathForGoogleCloudServices": vpc != nil,
                        "sslMode": AnyEncodable(sslMode?.rawValue),
                    ],
                ]
                if primary {
                    settings["availabilityType"] = AnyEncodable(availability.rawValue)
                    settings["backupConfiguration"] = [
                        "enabled": backupsEnabled,
                        "pointInTimeRecoveryEnabled": engine.isPostgres
                            ? backupsEnabled && pointInTimeRecoveryEnabled
                            : nil,
                        "binaryLogEnabled": engine.isMySQL
                            ? backupsEnabled && pointInTimeRecoveryEnabled
                            : nil,
                    ]
                }
                return AnyEncodable(settings)
            }

            // Cloud SQL reserves a deleted instance's name for up to a week and
            // requires names to start with a letter. An explicit name built from
            // the GCP stage and a random suffix satisfies both. The suffix is
            // regenerated when the region or the engine family changes, since
            // neither can change in place. A version upgrade within one family
            // happens in place and keeps the name.
            let engineFamily = engine.isPostgres ? "postgres" : "mysql"
            func instanceName(_ parts: String...) -> Output<String> {
                GCP.uniqueName(
                    tokenize(([context.gcpStage, name] + parts).joined(separator: " "), maxLength: 40),
                    resourceName: ([name] + parts + ["instance"]).joined(separator: "-"),
                    keepers: ["region": region, "engine": engineFamily],
                    context: context
                )
            }

            instance = Resource(
                name: name,
                type: "gcp:sql:DatabaseInstance",
                properties: [
                    "project": projectID,
                    "name": instanceName(),
                    "region": region,
                    "databaseVersion": engine.databaseVersion,
                    "settings": settings(primary: true),
                    "deletionProtection": deletionProtection ?? context.isProduction,
                ],
                options: options,
                context: context,
                dependsOn: privateDependencies
            )

            database = Resource(
                name: "\(name)-database",
                type: "gcp:sql:Database",
                properties: [
                    "project": projectID,
                    "name": self.databaseName,
                    "instance": instance.name,
                ],
                options: options,
                context: context,
                dependsOn: [instance]
            )

            let primaryInstance = instance
            readReplicas = (0..<readReplicaCount).map { index in
                Resource(
                    name: "\(name)-read-replica-\(index + 1)",
                    type: "gcp:sql:DatabaseInstance",
                    properties: [
                        "project": projectID,
                        "name": instanceName("read", "replica", "\(index + 1)"),
                        "region": region,
                        "databaseVersion": engine.databaseVersion,
                        "masterInstanceName": primaryInstance.name,
                        "settings": settings(primary: false),
                        "deletionProtection": deletionProtection ?? context.isProduction,
                    ],
                    options: options,
                    context: context,
                    dependsOn: [primaryInstance] + privateDependencies
                )
            }
        }
    }
}

extension GCP.SQLDatabase {
    /// Connection security for the primary and all read replicas. Omitting
    /// the mode leaves Cloud SQL's default in effect.
    public enum SSLMode: String, Sendable {
        case allowUnencryptedAndEncrypted = "ALLOW_UNENCRYPTED_AND_ENCRYPTED"
        case encryptedOnly = "ENCRYPTED_ONLY"
        case trustedClientCertificateRequired = "TRUSTED_CLIENT_CERTIFICATE_REQUIRED"
    }

    public struct Engine: Sendable {
        public let databaseVersion: String
        public let port: Int
        public let scheme: String

        fileprivate var isPostgres: Bool {
            family == .postgres
        }

        fileprivate var isMySQL: Bool {
            family == .mysql
        }

        fileprivate var iamAuthenticationFlag: String {
            isPostgres ? "cloudsql.iam_authentication" : "cloudsql_iam_authentication"
        }

        public init(databaseVersion: String, port: Int, scheme: String) {
            precondition(
                databaseVersion.hasPrefix("POSTGRES_") || databaseVersion.hasPrefix("MYSQL_"),
                "Cloud SQL supports PostgreSQL or MySQL database versions"
            )
            self.databaseVersion = databaseVersion
            self.port = port
            self.scheme = scheme
        }

        public static let mysql8 = Self(
            databaseVersion: "MYSQL_8_0",
            port: 3306,
            scheme: "mysql"
        )

        public static let postgres15 = Self(
            databaseVersion: "POSTGRES_15",
            port: 5432,
            scheme: "postgres"
        )

        public static let postgres16 = Self(
            databaseVersion: "POSTGRES_16",
            port: 5432,
            scheme: "postgres"
        )

        public static let postgres17 = Self(
            databaseVersion: "POSTGRES_17",
            port: 5432,
            scheme: "postgres"
        )

        private enum Family {
            case mysql
            case postgres
        }

        private var family: Family {
            databaseVersion.hasPrefix("POSTGRES_") ? .postgres : .mysql
        }
    }

    public enum Availability: String, Equatable, Sendable {
        case zonal = "ZONAL"
        case regional = "REGIONAL"
    }
}

extension GCP.SQLDatabase {
    /// Grants the identity connector access to this instance and its read replicas.
    /// Database privileges, such as table access, are managed inside Cloud SQL.
    @discardableResult
    public func allowConnections(from serviceAccount: GCP.ServiceAccount) -> Self {
        _ = connectionAccessGrants(for: serviceAccount)
        return self
    }

    private func connectionAccessGrants(
        for serviceAccount: GCP.ServiceAccount
    ) -> [any ResourceProvider] {
        // Both roles are granted through project IAM. Without a condition, a
        // link to one database authorizes connections to every instance in it.
        var grants: [any ResourceProvider] = []
        let roles: [GCP.IAMRole] =
            iamAuthenticationEnabled ? [.cloudSQLClient, .cloudSQLInstanceUser] : [.cloudSQLClient]
        for target in [instance] + readReplicas {
            for role in roles {
                grants.append(
                    GCP.projectRoleGrant(
                        role,
                        member: serviceAccount.member,
                        bindingName: serviceAccount.resource.chosenName,
                        restrictedTo: "projects/\(target.gcpProjectID)/instances/\(target.name)",
                        options: target.options,
                        context: target.context
                    )
                )
            }
        }
        if iamAuthenticationEnabled {
            grants.append(createIAMUser(for: serviceAccount))
        }
        return grants
    }

    @discardableResult
    public func createIAMUser(for serviceAccount: GCP.ServiceAccount) -> Resource {
        precondition(
            iamAuthenticationEnabled,
            "IAM database users require iamAuthenticationEnabled"
        )
        let resourceName = "\(instance.chosenName)-iam-user-\(serviceAccount.resource.chosenName)"
        // PostgreSQL omits this suffix; MySQL's creation API requires the full
        // email. The email is known when the project is generated, so the
        // username needs no deployment-time string function.
        let email = serviceAccount.literalEmail
        let username =
            engine.isPostgres
            ? String(email.dropLast(".gserviceaccount.com".count))
            : email
        return GCP.sharedResource(
            name: resourceName,
            type: "gcp:sql:User",
            properties: [
                "project": instance.gcpProjectID,
                "name": username,
                "instance": instance.name,
                "type": "CLOUD_IAM_SERVICE_ACCOUNT",
                // PostgreSQL cannot drop a role that owns objects or holds grants,
                // which an application's database user usually does. Removing the
                // link leaves the role in the database instead of failing.
                "deletionPolicy": engine.isPostgres ? "ABANDON" : nil,
            ],
            options: GCP.derivedOptions(instance.options),
            context: instance.context,
            dependsOn: [instance, serviceAccount]
        )
    }
}

extension GCP.SQLDatabase: GCPLinkable {
    public var properties: LinkProperties? {
        .init(
            type: "sqldb",
            name: instance.chosenName,
            properties: [
                "connectionName": connectionName,
                "databaseName": databaseName,
                "port": "\(port)",
                "scheme": engine.scheme,
            ]
        )
    }

    public func accessGrants(to serviceAccount: GCP.ServiceAccount) -> [any ResourceProvider] {
        connectionAccessGrants(for: serviceAccount)
    }
}
