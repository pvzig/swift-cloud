import CloudSDK
import GoogleCloudSecretManagerV1
import GoogleGax

/// Reads versions of one secret through a caller-owned SDK client. Payloads stay
/// at runtime; this adapter neither logs them nor adds them to deployment state.
public struct SecretClient: Sendable {
    public let binding: SecretBinding
    private let client: any GoogleCloudSecretManagerV1.Clients.SecretManagerServiceProtocol

    public init(
        _ binding: SecretBinding,
        client: any GoogleCloudSecretManagerV1.Clients.SecretManagerServiceProtocol
    ) {
        self.binding = binding
        self.client = client
    }

    /// Returns the native response, preserving the resolved version name and
    /// CRC32C metadata for callers that verify payload integrity. `latest` is
    /// resolved by the service on every call; this adapter does not cache values.
    public func access(
        version: String = "latest",
        options: RequestOptions = .init()
    ) async throws -> AccessSecretVersionResponse {
        let name = try binding.versionName(version)
        return try await client.accessSecretVersion(
            request: .init().with { $0.name = name },
            options: options
        )
    }
}
