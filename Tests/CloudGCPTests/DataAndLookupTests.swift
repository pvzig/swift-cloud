import Testing

@testable import CloudCore
@testable import CloudGCP

@Suite("GCP managed data and lookups")
struct DataAndLookupTests {
    @Test("Firestore and Spanner encode indexes, autoscaling, schemas, IAM, and links")
    func managedData() throws {
        let context = makeContext(stage: "production")
        let identity = GCP.ServiceAccount("backend", context: context)
        let firestore = GCP.FirestoreDatabase(
            "documents",
            indexes: [
                .init(
                    collection: "messages",
                    fields: [.ascending("roomID"), .descending("createdAt")]
                )
            ],
            context: context
        )
        let archive = GCP.FirestoreDatabase(
            "archive",
            databaseID: "archive",
            context: context
        )
        let spannerInstance = GCP.Spanner.Instance(
            "global-data",
            capacity: .autoscaling(.init(minimumProcessingUnits: 1_000, maximumProcessingUnits: 2_000)),
            context: context
        )
        let spanner = GCP.Spanner.Database(
            "accounts",
            instance: spannerInstance,
            schema: ["CREATE TABLE Accounts (AccountId STRING(36) NOT NULL) PRIMARY KEY (AccountId)"],
            context: context
        )
        let service = GCP.CloudRunService(
            "backend",
            image: "us-docker.pkg.dev/example/backend:latest",
            serviceAccount: identity,
            context: context
        ).link([firestore, archive, spanner]).link(firestore)

        let firestoreProperties = try properties(
            type: "gcp:firestore:Database",
            in: context,
            chosenName: "documents"
        )
        #expect(firestoreProperties["name"] as? String == "production-documents")
        #expect(firestoreProperties["deleteProtectionState"] as? String == "DELETE_PROTECTION_ENABLED")
        // The provider's ABANDON default would leave the database behind on removal.
        #expect(firestoreProperties["deletionPolicy"] as? String == "DELETE")
        let index = try properties(type: "gcp:firestore:Index", in: context)
        let fields = try #require(index["fields"] as? [[String: Any]])
        #expect(fields.count == 2)
        #expect(fields[1]["order"] as? String == "DESCENDING")

        let instance = try properties(type: "gcp:spanner:Instance", in: context)
        #expect(instance["displayName"] as? String == "production-global-data")
        // The managed autoscaler is unavailable in Standard edition.
        #expect(instance["edition"] as? String == "ENTERPRISE")
        #expect(instance["forceDestroy"] as? Bool == false)
        let autoscaling = try #require(instance["autoscalingConfig"] as? [String: Any])
        let limits = try #require(autoscaling["autoscalingLimits"] as? [String: Any])
        #expect(limits["maxProcessingUnits"] as? Int == 2_000)
        let database = try properties(type: "gcp:spanner:Database", in: context)
        #expect(database["deletionProtection"] as? Bool == true)
        #expect((database["ddls"] as? [String])?.count == 1)

        let projectGrants = try context.store.resources
            .filter { $0.type == "gcp:projects:IAMMember" }
            .map { try properties(of: $0) }
        #expect(projectGrants.count == 2)
        let expressions = try projectGrants.map { grant in
            #expect(grant["role"] as? String == "roles/datastore.user")
            #expect(grant["member"] as? String == identity.member.description)
            let condition = try #require(grant["condition"] as? [String: String])
            return try #require(condition["expression"])
        }
        #expect(
            Set(expressions) == [
                #"resource.name == "projects/example-project/databases/production-documents""#,
                #"resource.name == "projects/example-project/databases/production-archive""#,
            ])
        #expect(context.store.resources.contains { $0.type == "gcp:spanner:DatabaseIAMMember" })
        #expect(service.environment.values.keys.contains("FIRESTORE_DOCUMENTS_NAME"))
        #expect(service.environment.values.keys.contains("SPANNER_ACCOUNTS_NAME"))
    }

    @Test("Firestore names databases per stage unless the default singleton is explicit")
    func firestoreDatabaseIDs() throws {
        let featureContext = makeContext(stage: "feature-x")
        let mainContext = makeContext(stage: "main")
        _ = GCP.FirestoreDatabase("documents", context: featureContext)
        _ = GCP.FirestoreDatabase("documents", databaseID: "archive", context: mainContext)

        let featureDatabase = try properties(type: "gcp:firestore:Database", in: featureContext)
        let mainDatabase = try properties(type: "gcp:firestore:Database", in: mainContext)
        #expect(featureDatabase["name"] as? String == "feature-x-documents")
        #expect(mainDatabase["name"] as? String == "main-archive")

        let defaultContext = makeContext(stage: "production")
        _ = GCP.FirestoreDatabase(
            "default-database",
            databaseID: "(default)",
            context: defaultContext
        )
        let defaultDatabase = try properties(type: "gcp:firestore:Database", in: defaultContext)
        #expect(defaultDatabase["name"] as? String == "(default)")
    }

    @Test("The default Firestore database uses its own provider project for authorization")
    func firestoreGrantProject() throws {
        let context = makeContext()
        let account = GCP.ServiceAccount("reader", context: context)
        let provider = GCP.Provider("secondary", projectID: "secondary-project", context: context)
        let firestore = GCP.FirestoreDatabase(
            "documents", databaseID: "(default)", options: .provider(provider), context: context
        )
        let grants = firestore.accessGrants(to: account)
        let grant = try properties(of: #require(grants.first).resource)
        #expect(grant["project"] as? String == "secondary-project")
        let condition = try #require(grant["condition"] as? [String: String])
        #expect(condition["expression"] == #"resource.name == "projects/secondary-project/databases/(default)""#)
    }

    @Test("Project, network, subnetwork, and DNS lookups emit Pulumi invokes")
    func lookups() throws {
        let context = makeContext()
        _ = GCP.getProject(context: context)
        _ = GCP.Compute.getNetwork(name: "default", context: context)
        _ = GCP.Compute.getSubnetwork(name: "private", context: context)
        _ = GCP.DNS.getManagedZone(name: "example-zone", context: context)

        let definitions = try variableDefinitions(in: context)
        #expect(definitions.count == 4)
        let functions = definitions.values.compactMap { definition -> String? in
            guard
                let definition = definition as? [String: Any],
                let invocation = definition["fn::invoke"] as? [String: Any]
            else {
                return nil
            }
            return invocation["function"] as? String
        }
        #expect(
            Set(functions) == [
                "gcp:compute:getNetwork",
                "gcp:compute:getSubnetwork",
                "gcp:dns:getManagedZone",
                "gcp:organizations:getProject",
            ]
        )
    }

    @Test("Lookup identities include project and region")
    func lookupIdentity() throws {
        let context = makeContext()
        _ = GCP.Compute.getNetwork(name: "default", project: "project-a", context: context)
        _ = GCP.Compute.getNetwork(name: "default", project: "project-b", context: context)
        _ = GCP.Compute.getSubnetwork(
            name: "default",
            location: .usEast1,
            project: "project-a",
            context: context
        )
        _ = GCP.Compute.getSubnetwork(
            name: "default",
            location: .europeWest1,
            project: "project-a",
            context: context
        )
        _ = GCP.DNS.getManagedZone(name: "primary", project: "project-a", context: context)
        _ = GCP.DNS.getManagedZone(name: "primary", project: "project-b", context: context)

        let definitions = try variableDefinitions(in: context)
        #expect(definitions.count == 6)
    }

    @Test("Spanner rejects invalid processing-unit increments")
    func invalidSpannerCapacity() async {
        await #expect(processExitsWith: .failure) {
            _ = GCP.Spanner.Instance(
                "database",
                capacity: .processingUnits(150),
                context: makeContext()
            )
        }
        await #expect(processExitsWith: .failure) {
            _ = GCP.Spanner.Instance(
                "database",
                capacity: .autoscaling(
                    .init(minimumProcessingUnits: 100, maximumProcessingUnits: 1_500)
                ),
                context: makeContext()
            )
        }
        await #expect(processExitsWith: .failure) {
            _ = GCP.Spanner.Instance(
                "database",
                edition: .standard,
                capacity: .autoscaling(.init()),
                context: makeContext()
            )
        }
    }

    @Test("Non-production Spanner instances can be removed after their first backup")
    func spannerForceDestroy() throws {
        let context = makeContext()
        _ = GCP.Spanner.Instance("database", context: context)
        let instance = try properties(type: "gcp:spanner:Instance", in: context)
        #expect(instance["forceDestroy"] as? Bool == true)
        #expect(instance["edition"] as? String == "STANDARD")
    }

    @Test("Firestore indexes keep their logical names when reordered")
    func firestoreIndexNames() throws {
        func definitions(_ indexes: [GCP.FirestoreDatabase.Index]) throws -> [String: String] {
            let database = GCP.FirestoreDatabase("documents", indexes: indexes, context: makeContext())
            return try definitionsByName(database.indexes)
        }
        let byRoom = GCP.FirestoreDatabase.Index(
            collection: "messages",
            fields: [.ascending("roomID"), .descending("createdAt")]
        )
        let byAuthor = GCP.FirestoreDatabase.Index(
            collection: "messages",
            fields: [.ascending("authorID"), .descending("createdAt")]
        )
        let forward = try definitions([byRoom, byAuthor])
        let reverse = try definitions([byAuthor, byRoom])
        #expect(forward.count == 2)
        #expect(forward == reverse)
    }

    @Test("Explicit Spanner display names obey the API length range")
    func invalidSpannerDisplayName() async {
        await #expect(processExitsWith: .failure) {
            _ = GCP.Spanner.Instance(
                "database",
                displayName: "db",
                context: makeContext()
            )
        }
    }
}
