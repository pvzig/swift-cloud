import Testing

@testable import CloudCore
@testable import CloudGCP

@Suite("GCP Cloud SQL")
struct SQLDatabaseTests {
    @Test("Cloud SQL emits a protected PostgreSQL instance and logical database")
    func databaseShape() throws {
        let context = makeContext(stage: "production")
        let serviceAccount = GCP.ServiceAccount("backend", context: context)
        let database = GCP.SQLDatabase(
            "main",
            engine: .postgres16,
            databaseName: "app",
            context: context
        ).allowConnections(from: serviceAccount)

        #expect(database.connectionName.description == "${production-main.connectionName}")
        #expect(database.port == 5432)

        let instance = try properties(type: "gcp:sql:DatabaseInstance", in: context)
        #expect(instance["databaseVersion"] as? String == "POSTGRES_16")
        // Explicit, letter-led names with a random suffix, because Cloud SQL
        // reserves deleted instance names for up to a week.
        #expect(instance["name"] as? String == "production-main-${production-main-instance-name-suffix.hex}")
        #expect(instance["region"] as? String == "us-east1")
        #expect(instance["deletionProtection"] as? Bool == true)

        let settings = try #require(instance["settings"] as? [String: Any])
        #expect(settings["tier"] as? String == "db-custom-1-3840")
        #expect(settings["edition"] as? String == "ENTERPRISE")
        let ipConfiguration = try #require(settings["ipConfiguration"] as? [String: Any])
        #expect(ipConfiguration["ipv4Enabled"] as? Bool == true)

        let logicalDatabase = try properties(type: "gcp:sql:Database", in: context)
        #expect(logicalDatabase["name"] as? String == "app")
        #expect(logicalDatabase["instance"] as? String == "${production-main.name}")

        let role = try properties(type: "gcp:projects:IAMMember", in: context)
        #expect(role["role"] as? String == "roles/cloudsql.client")
        #expect(role["member"] as? String == "serviceAccount:${production-backend-service-account.email}")

        let user = try properties(type: "gcp:sql:User", in: context)
        #expect(user["type"] as? String == "CLOUD_IAM_SERVICE_ACCOUNT")
        // PostgreSQL IAM usernames drop the domain suffix, which is known when the
        // project is generated, so no string function is needed.
        #expect(user["name"] as? String == "production-backend@example-project.iam")
        #expect(user["deletionPolicy"] as? String == "ABANDON")
        #expect(context.store.variables.isEmpty)
    }

    @Test("Instances on digit-led stages get valid names")
    func digitLedStageNames() throws {
        let context = makeContext(stage: "123-fix-login")
        let database = GCP.SQLDatabase("db", readReplicaCount: 1, context: context)

        for instance in [database.instance] + database.readReplicas {
            let name = try #require(try properties(of: instance)["name"] as? String)
            #expect(name.hasPrefix(context.gcpStage))
            #expect(name.first?.isLetter == true)
        }
        let suffixes = context.store.resources.filter { $0.type == "random:RandomId" }
        #expect(suffixes.count == 2)
        let suffix = try #require(suffixes.first)
        let keepers = try #require(try properties(of: suffix)["keepers"] as? [String: Any])
        #expect(keepers["region"] as? String == "us-east1")
        #expect(keepers["engine"] as? String == "postgres")
    }

    @Test("Link grants land in the database's project")
    func crossProjectGrants() throws {
        let context = makeContext()
        let data = GCP.Provider("data", projectID: "data-project", context: context)
        let serviceAccount = GCP.ServiceAccount("backend", context: context)
        _ = GCP.SQLDatabase("main", options: .provider(data), context: context)
            .allowConnections(from: serviceAccount)

        let grants = context.store.resources.filter { $0.type == "gcp:projects:IAMMember" }
        #expect(grants.count == 2)
        for grant in grants {
            #expect(try properties(of: grant)["project"] as? String == "data-project")
        }
    }

    @Test(
        "Cloud SQL applies its edition to both primary and replicas",
        arguments: [GCP.SQLDatabase.Edition.enterprise, .enterprisePlus]
    )
    func replicaEdition(edition: GCP.SQLDatabase.Edition) throws {
        let context = makeContext()
        let tier = edition == .enterprise ? "db-custom-1-3840" : "db-perf-optimized-N-2"
        let database = GCP.SQLDatabase(
            "main",
            tier: tier,
            edition: edition,
            readReplicaCount: 1,
            context: context
        )

        for instance in [database.instance] + database.readReplicas {
            let instanceProperties = try properties(of: instance)
            let settings = try #require(instanceProperties["settings"] as? [String: Any])
            #expect(settings["tier"] as? String == tier)
            #expect(settings["edition"] as? String == edition.rawValue)
        }
    }

    @Test("MySQL IAM users retain the full service-account email")
    func mysqlIAMUser() throws {
        let context = makeContext()
        let serviceAccount = GCP.ServiceAccount("backend", context: context)
        _ = GCP.SQLDatabase("main", engine: .mysql8, context: context)
            .allowConnections(from: serviceAccount)

        let user = try properties(type: "gcp:sql:User", in: context)
        #expect(user["name"] as? String == "testing-backend@example-project.iam.gserviceaccount.com")
        #expect(user["deletionPolicy"] as? String == nil)
        #expect(user["type"] as? String == "CLOUD_IAM_SERVICE_ACCOUNT")
        #expect(context.store.variables.isEmpty)
    }

    @Test("Engine family comes from databaseVersion, not the connection scheme")
    func engineFamily() throws {
        let context = makeContext()
        _ = GCP.SQLDatabase(
            "main",
            engine: .init(
                databaseVersion: "POSTGRES_16",
                port: 5432,
                scheme: "postgresql"
            ),
            context: context
        )

        let instance = try properties(type: "gcp:sql:DatabaseInstance", in: context)
        let settings = try #require(instance["settings"] as? [String: Any])
        let flags = try #require(settings["databaseFlags"] as? [[String: Any]])
        #expect(flags.first?["name"] as? String == "cloudsql.iam_authentication")
    }

    @Test("Password-auth databases do not create invalid IAM database users")
    func passwordAuthenticationLink() throws {
        let context = makeContext()
        let runtime = GCP.ServiceAccount("backend", context: context)
        let database = GCP.SQLDatabase(
            "main",
            iamAuthenticationEnabled: false,
            context: context
        )
        _ = GCP.CloudRunService(
            "backend",
            image: "us-docker.pkg.dev/example/backend:latest",
            serviceAccount: runtime,
            context: context
        ).link(database)

        #expect(context.store.resources.contains { $0.type == "gcp:sql:User" } == false)
        let roles = context.store.resources.filter { $0.type == "gcp:projects:IAMMember" }
        #expect(roles.count == 1)
        let grant = try properties(type: "gcp:projects:IAMMember", in: context)
        #expect(grant["role"] as? String == "roles/cloudsql.client")
    }

    @Test("Cloud SQL rejects configurations without a viable network path")
    func missingNetworkPath() async {
        await #expect(processExitsWith: .failure) {
            _ = GCP.SQLDatabase(
                "main",
                publicIPv4: false,
                context: makeContext()
            )
        }
    }

    @Test("Regional Cloud SQL requires backups")
    func regionalBackups() async {
        await #expect(processExitsWith: .failure) {
            _ = GCP.SQLDatabase(
                "main",
                backupsEnabled: false,
                availability: .regional,
                context: makeContext()
            )
        }
    }

    @Test("Regional MySQL requires binary logging")
    func regionalMySQLBinaryLogging() async {
        await #expect(processExitsWith: .failure) {
            _ = GCP.SQLDatabase(
                "main",
                engine: .mysql8,
                pointInTimeRecoveryEnabled: false,
                availability: .regional,
                context: makeContext()
            )
        }
    }
}
