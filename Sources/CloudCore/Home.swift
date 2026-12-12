import Foundation

public protocol HomeProviderItem: Codable, Sendable {}

public struct HomeProviderPassphrase: HomeProviderItem {
    public let password: String

    fileprivate init() throws {
        self.password = try Data.random(length: 32).hexEncodedString()
    }

    /// Generates a new random passphrase, for providers that customize how a
    /// missing passphrase is created.
    public static func generate() throws -> Self {
        try Self()
    }
}

public protocol HomeProvider: Sendable {
    func bootstrap(with context: Context) async throws

    /// Returns whether `error`, thrown by ``getItem(fileName:with:)``, means that
    /// the requested home item does not exist.
    ///
    /// Providers must distinguish absence from authentication, authorization,
    /// transport, and tooling failures. Swift Cloud only creates a new passphrase
    /// or starts from empty state for an item that is known to be absent, so
    /// misclassifying a failure as absence can make existing secrets
    /// undecryptable. There is deliberately no default implementation: a
    /// provider that forwards to another home should forward this too.
    func isItemNotFoundError(_ error: any Error) -> Bool

    func passphrase(with context: Context) async throws -> String

    func putItem<T: HomeProviderItem>(_ item: T, fileName: String, with context: Context) async throws

    func getItem<T: HomeProviderItem>(fileName: String, with context: Context) async throws -> T
}

extension HomeProvider {
    public func passphrase(with context: Context) async throws -> String {
        let fileName = "passphrase"
        do {
            let password: HomeProviderPassphrase = try await getItem(
                fileName: fileName,
                with: context
            )
            return password.password
        } catch let error where isItemNotFoundError(error) {
            let passphrase = try HomeProviderPassphrase()
            try await putItem(passphrase, fileName: fileName, with: context)
            return passphrase.password
        }
    }
}

extension HomeProvider {
    public func contextualFileName(_ fileName: String, with context: Context) -> String {
        "\(context.name)/\(context.stage)/\(tokenize(fileName)).json"
    }
}

extension HomeProvider {
    @discardableResult
    internal func pullState(context: Context, retryPublication: Bool = false) async throws -> String? {
        try await StackCheckpoint(context: context).restore(
            from: self, context: context, retryPublication: retryPublication)
    }

}

extension AnyCodable: HomeProviderItem {}
