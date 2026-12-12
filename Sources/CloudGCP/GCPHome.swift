import Foundation
import CloudCore
import GoogleCloudStorage
import GoogleGax

extension GCP {
    /// Persists Swift Cloud passphrases and local Pulumi snapshots in Cloud Storage.
    ///
    /// The default clients use Application Default Credentials. They are created
    /// on first use and reused for this home's lifetime. Bucket names, object
    /// paths, and JSON payloads remain compatible with existing GCS homes.
    public struct Home: HomeProvider {
        private let projectID: String
        private let location: Region
        private let storage: HomeStorage

        /// `clientOptions` applies to both object and bucket requests. Configure
        /// credentials and a quota project here when ADC defaults do not apply.
        public init(
            projectID: String,
            location: Region = .usCentral1,
            clientOptions: ClientOptions = .init()
        ) {
            self.projectID = projectID
            self.location = location
            self.storage = HomeStorage(clientOptions: clientOptions)
        }

        /// Supplies configured SDK clients, including credentials, endpoints, or
        /// protocol implementations for tests. Neither client performs I/O here.
        public init(
            projectID: String,
            location: Region = .usCentral1,
            storageClient: any StorageProtocol,
            controlClient: any StorageControlProtocol
        ) {
            self.projectID = projectID
            self.location = location
            self.storage = HomeStorage(storageClient: storageClient, controlClient: controlClient)
        }

        public func bootstrap(with context: Context) async throws {
            if try await storage.projectOwnsBucket(bucketName, projectID: projectID) {
                return
            }
            do {
                try await storage.createBucket(bucketName, projectID: projectID, location: location.rawValue)
            } catch {
                try HomeStorage.propagateCancellation(error)
                // An ambiguous create or a concurrent winner is safe only when
                // listing the configured project proves ownership of this name.
                guard try await storage.projectOwnsBucket(bucketName, projectID: projectID) else {
                    throw Error.homeBucketUnavailable(bucket: bucketName, projectID: projectID, underlying: error)
                }
            }
        }

        public func passphrase(with context: Context) async throws -> String {
            let fileName = "passphrase"
            do {
                let passphrase: HomeProviderPassphrase = try await getItem(fileName: fileName, with: context)
                return passphrase.password
            } catch let error where isItemNotFoundError(error) {
                let passphrase = try HomeProviderPassphrase.generate()
                do {
                    try await putItem(passphrase, fileName: fileName, with: context, ifAbsent: true)
                    return passphrase.password
                } catch {
                    try HomeStorage.propagateCancellation(error)
                    // Read back the winner after a conflict or an upload whose
                    // response was lost. Never overwrite an existing passphrase.
                    do {
                        let existing: HomeProviderPassphrase = try await getItem(fileName: fileName, with: context)
                        return existing.password
                    } catch let readError where isItemNotFoundError(readError) {
                        // Nothing was stored, so the write itself failed. Report
                        // that failure rather than the missing item it left behind.
                        throw error
                    }
                }
            }
        }

        public func isItemNotFoundError(_ error: any Swift.Error) -> Bool {
            if case Error.itemNotFound = error {
                return true
            }
            return false
        }

        public func putItem<T: HomeProviderItem>(
            _ item: T,
            fileName: String,
            with context: Context
        ) async throws {
            try await putItem(item, fileName: fileName, with: context, ifAbsent: false)
        }

        private func putItem<T: HomeProviderItem>(
            _ item: T,
            fileName: String,
            with context: Context,
            ifAbsent: Bool
        ) async throws {
            try Task.checkCancellation()
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try await storage.write(
                encoder.encode(item),
                bucket: bucketName,
                object: contextualFileName(fileName, with: context),
                ifAbsent: ifAbsent
            )
        }

        public func getItem<T: HomeProviderItem>(fileName: String, with context: Context) async throws -> T {
            let data = try await storage.read(bucket: bucketName, object: contextualFileName(fileName, with: context))
            try Task.checkCancellation()
            return try JSONDecoder().decode(T.self, from: data)
        }

        private var bucketName: String {
            "swift-cloud-assets-\(tokenize(projectID))"
        }

    }
}

extension GCP.Home {
    public enum Error: Swift.Error, CustomStringConvertible {
        /// Only a confirmed not-found response before an object body is read.
        case itemNotFound(bucket: String, object: String)
        case homeBucketUnavailable(bucket: String, projectID: String, underlying: any Swift.Error)

        public var description: String {
            switch self {
            case .itemNotFound(let bucket, let object):
                return "The Swift Cloud home item gs://\(bucket)/\(object) does not exist."
            case .homeBucketUnavailable(let bucket, let projectID, let underlying):
                return """
                    The Swift Cloud home bucket gs://\(bucket) does not belong to project \
                    \(projectID) and could not be created. The identity running Swift Cloud \
                    needs storage.buckets.list and storage.buckets.create on \(projectID). \
                    A name owned by another project cannot be used for this home.
                    \(underlying)
                    """
            }
        }
    }
}

extension HomeProvider where Self == GCP.Home {
    public static func gcp(
        projectID: String,
        location: GCP.Region = .usCentral1,
        clientOptions: ClientOptions = .init()
    ) -> Self {
        .init(projectID: projectID, location: location, clientOptions: clientOptions)
    }
}
