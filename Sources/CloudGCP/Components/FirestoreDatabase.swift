import CloudCore

extension GCP {
    /// A Firestore database and its declared composite indexes.
    public struct FirestoreDatabase: GCPComponent {
        public let database: Resource
        public let indexes: [Resource]
        public let databaseID: String

        public var name: Output<String> {
            database.name
        }

        public init(
            _ name: String,
            databaseID: String? = nil,
            locationID: String? = nil,
            mode: Mode = .native,
            edition: Edition = .standard,
            concurrencyMode: ConcurrencyMode = .pessimistic,
            pointInTimeRecoveryEnabled: Bool = true,
            deletionProtection: Bool? = nil,
            indexes: [Index] = [],
            options: Resource.Options? = nil,
            context: Context = .current
        ) {
            let requestedDatabaseID = databaseID ?? name
            precondition(requestedDatabaseID.isEmpty == false, "databaseID must not be empty")
            precondition(
                edition == .standard || mode == .native,
                "Firestore Enterprise edition requires native mode"
            )
            precondition(
                requestedDatabaseID != "(default)" || edition == .standard,
                "the default Firestore database requires Standard edition"
            )
            let physicalDatabaseID =
                requestedDatabaseID == "(default)"
                ? requestedDatabaseID
                : tokenize(context.gcpStage, requestedDatabaseID, maxLength: 63)
            precondition(
                physicalDatabaseID == "(default)" || physicalDatabaseID.count >= 4,
                "Firestore database IDs must contain at least four characters"
            )
            self.databaseID = physicalDatabaseID

            database = Resource(
                name: name,
                type: "gcp:firestore:Database",
                properties: [
                    "project": GCP.projectID(options: options, context: context),
                    "name": physicalDatabaseID,
                    "locationId": locationID
                        ?? GCP.resolvedRegion(nil, options: options, context: context).rawValue,
                    "type": mode.rawValue,
                    "databaseEdition": edition.rawValue,
                    "concurrencyMode": concurrencyMode.rawValue,
                    "pointInTimeRecoveryEnablement": pointInTimeRecoveryEnabled
                        ? "POINT_IN_TIME_RECOVERY_ENABLED"
                        : "POINT_IN_TIME_RECOVERY_DISABLED",
                    "deleteProtectionState": (deletionProtection ?? context.isProduction)
                        ? "DELETE_PROTECTION_ENABLED"
                        : "DELETE_PROTECTION_DISABLED",
                    // The provider defaults to ABANDON, which leaves the database
                    // behind on removal or replacement and makes the next create of
                    // the same ID fail. Deletion protection still blocks deletes.
                    "deletionPolicy": "DELETE",
                ],
                options: options,
                context: context
            )
            let databaseResource = database

            // Indexes are named by their definition rather than their position,
            // so reordering the list changes nothing, and changing an index creates
            // the new one before deleting the old.
            let indexNames = indexes.map { "\(name)-\(Self.identity(of: $0))" }
            precondition(
                Set(indexNames).count == indexNames.count,
                "Firestore indexes must not be declared twice"
            )
            self.indexes = zip(indexes, indexNames).map { index, indexName in
                Resource(
                    name: indexName,
                    type: "gcp:firestore:Index",
                    properties: [
                        "project": GCP.projectID(options: options, context: context),
                        "database": physicalDatabaseID,
                        "collection": index.collection,
                        "queryScope": index.queryScope.rawValue,
                        "fields": index.fields.map(\.properties),
                    ],
                    options: options,
                    context: context,
                    dependsOn: [databaseResource]
                )
            }
        }
    }
}

extension GCP.FirestoreDatabase {
    public enum Mode: String, Sendable {
        case datastore = "DATASTORE_MODE"
        case native = "FIRESTORE_NATIVE"
    }

    public enum Edition: String, Sendable {
        case enterprise = "ENTERPRISE"
        case standard = "STANDARD"
    }

    public enum ConcurrencyMode: String, Sendable {
        case optimistic = "OPTIMISTIC"
        case optimisticWithEntityGroups = "OPTIMISTIC_WITH_ENTITY_GROUPS"
        case pessimistic = "PESSIMISTIC"
    }

    public struct Index: Sendable {
        public let collection: String
        public let queryScope: QueryScope
        public let fields: [Field]

        public init(
            collection: String,
            queryScope: QueryScope = .collection,
            fields: [Field]
        ) {
            precondition(collection.isEmpty == false, "index collections must not be empty")
            precondition(fields.isEmpty == false, "indexes require at least one field")
            self.collection = collection
            self.queryScope = queryScope
            self.fields = fields
        }
    }

    fileprivate static func identity(of index: Index) -> String {
        let fields = index.fields.map(\.identity).joined(separator: ",")
        return "\(index.collection)-index-\(digest(index.queryScope.rawValue, fields))"
    }

    public enum QueryScope: String, Sendable {
        case collection = "COLLECTION"
        case collectionGroup = "COLLECTION_GROUP"
        case collectionRecursive = "COLLECTION_RECURSIVE"
    }

    public enum Field: Sendable {
        case arrayContains(String)
        case ascending(String)
        case descending(String)

        fileprivate var identity: String {
            switch self {
            case .arrayContains(let path): "\(path):contains"
            case .ascending(let path): "\(path):asc"
            case .descending(let path): "\(path):desc"
            }
        }

        fileprivate var properties: AnyEncodable {
            switch self {
            case .arrayContains(let path):
                ["fieldPath": path, "arrayConfig": "CONTAINS"]
            case .ascending(let path):
                ["fieldPath": path, "order": "ASCENDING"]
            case .descending(let path):
                ["fieldPath": path, "order": "DESCENDING"]
            }
        }
    }
}

extension GCP.FirestoreDatabase: GCPLinkable {
    public var properties: LinkProperties? {
        .init(
            type: "firestore",
            name: database.chosenName,
            properties: [
                "name": name,
                "project_id": database.gcpProjectID,
            ]
        )
    }

    public func accessGrants(to serviceAccount: GCP.ServiceAccount) -> [any ResourceProvider] {
        [
            GCP.projectRoleGrant(
                .datastoreUser,
                member: serviceAccount.member,
                bindingName: serviceAccount.resource.chosenName,
                restrictedTo: "projects/\(database.gcpProjectID)/databases/\(databaseID)",
                options: database.options,
                context: database.context
            )
        ]
    }
}
