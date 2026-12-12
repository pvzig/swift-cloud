import CloudSDK
import Foundation
import GoogleCloudSecretManagerV1
import GoogleGax
import SecretsRuntime
import Testing

@Suite("Bound Secret Manager runtime")
struct SecretClientTests {
    @Test func resolvesEachVersionAndPreservesIntegrityMetadata() async throws {
        let binding = try SecretBinding(project: "example", name: "api-key")
        let mock = Mock()
        let client = SecretClient(binding, client: mock)
        let first = try await client.access()
        _ = try await client.access(version: "8")
        #expect(await mock.names == ["\(binding.id)/versions/latest", "\(binding.id)/versions/8"])
        #expect(first.payload?.data == Data([0, 255]))
        #expect(first.payload?.dataCrc32C == 123)
        #expect(first.name == "\(binding.id)/versions/7")
    }

    actor Mock: GoogleCloudSecretManagerV1.Clients.SecretManagerServiceProtocol {
        var names: [String] = []

        func accessSecretVersion(
            request: AccessSecretVersionRequest, options: RequestOptions
        ) async throws -> AccessSecretVersionResponse {
            names.append(request.name)
            return .init().with {
                $0.name = "projects/example/secrets/api-key/versions/7"
                $0.payload = .init().with {
                    $0.data = Data([0, 255])
                    $0.dataCrc32C = 123
                }
            }
        }
    }
}
