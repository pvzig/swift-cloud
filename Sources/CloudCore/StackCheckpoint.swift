import Crypto
import Foundation

/// A write-ahead marker beside the local Pulumi checkpoint records which Home
/// revision a mutation started from. This also survives process termination.
struct StackCheckpoint {
    private struct Pending: Codable {
        let baseDigest: String?
        let initialLocalDigest: String
    }

    enum Failure: Error, CustomStringConvertible {
        case conflictingUpdate(local: String)
        case publication(local: String, mutation: (any Error)?, cause: any Error)

        var description: String {
            switch self {
            case .conflictingUpdate(let local):
                "The Home and the unpublished local checkpoint have both changed. Reconcile the checkpoint at \(local) with the Home before continuing."
            case .publication(let local, let mutation, let cause):
                (mutation.map { "Pulumi failed (\($0)). " } ?? "")
                    + "Could not publish the checkpoint at \(local) (\(cause)). The next mutating command retries publication."
            }
        }
    }

    let file: URL
    private var marker: URL { file.deletingPathExtension().appendingPathExtension("pending") }

    init(context: Context) {
        file = URL(fileURLWithPath: Context.cloudDirectory)
            .appending(path: ".pulumi/stacks/\(context.name)/\(context.stage).json")
    }

    private func encoded(_ state: AnyCodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(state)
    }

    private func digest(_ state: AnyCodable) throws -> String {
        try SHA256.hash(data: encoded(state)).hexEncodedString()
    }

    private func read() throws -> AnyCodable {
        try JSONDecoder().decode(AnyCodable.self, from: Data(contentsOf: file))
    }

    func restore(from home: any HomeProvider, context: Context, retryPublication: Bool) async throws -> String? {
        let remote: AnyCodable?
        do {
            let item: AnyCodable = try await home.getItem(fileName: "state", with: context)
            remote = item
        } catch let error where home.isItemNotFoundError(error) {
            remote = nil
        }
        let remoteDigest = try remote.map(digest)
        if FileManager.default.fileExists(atPath: marker.path) {
            let pending = try JSONDecoder().decode(Pending.self, from: Data(contentsOf: marker))
            let local = try read()
            let localDigest = try digest(local)
            if remoteDigest == localDigest || localDigest == pending.initialLocalDigest {
                try FileManager.default.removeItem(at: marker)
            } else {
                guard remoteDigest == pending.baseDigest else { throw Failure.conflictingUpdate(local: file.path) }
                if retryPublication {
                    try await publish(local, to: home, context: context)
                    return localDigest
                }
                // A preview or outputs command may inspect the latest checkpoint.
                return remoteDigest
            }
        }
        if let remote {
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoded(remote).write(to: file, options: .atomic)
        }
        return remoteDigest
    }

    private func publish(_ state: AnyCodable, to home: any HomeProvider, context: Context) async throws {
        try await home.putItem(state, fileName: "state", with: context)
        try FileManager.default.removeItem(at: marker)
    }

    func withMutation<T>(home: any HomeProvider, context: Context, baseDigest: String?, operation: () async throws -> T)
        async throws -> T
    {
        // stack select --create has already established the checkpoint on disk.
        let before = try Data(contentsOf: file)
        let initialLocalDigest = try digest(JSONDecoder().decode(AnyCodable.self, from: before))
        try JSONEncoder().encode(Pending(baseDigest: baseDigest, initialLocalDigest: initialLocalDigest)).write(
            to: marker, options: .atomic)
        let result: T
        do {
            result = try await operation()
        } catch let mutationError {
            do {
                if try Data(contentsOf: file) == before {
                    try FileManager.default.removeItem(at: marker)
                } else {
                    try await publish(read(), to: home, context: context)
                }
            } catch {
                throw Failure.publication(local: file.path, mutation: mutationError, cause: error)
            }
            throw mutationError
        }
        do {
            try await publish(read(), to: home, context: context)
        } catch {
            throw Failure.publication(local: file.path, mutation: nil, cause: error)
        }
        return result
    }
}
