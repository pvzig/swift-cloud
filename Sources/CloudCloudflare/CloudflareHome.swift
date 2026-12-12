import AsyncHTTPClient
import CloudCore
import Foundation

extension Cloudflare {
    public final class Home: HomeProvider, @unchecked Sendable {
        public enum Error: Swift.Error, Equatable {
            case itemNotFound
            case httpFailure(status: UInt)
        }
        public let accountId: String

        private let apiToken: String

        private let executeRequest: @Sendable (HTTPClientRequest) async throws -> HTTPClientResponse

        private let namespaceName = "swift-cloud-assets"

        private var namespace: Namespace?
        private let namespaceQueue = DispatchQueue(label: "cloudflare-namespace")

        private var baseURL: String {
            "https://api.cloudflare.com/client/v4/accounts/\(accountId)"
        }

        public convenience init(accountId: String, apiToken: String) {
            self.init(accountId: accountId, apiToken: apiToken) { request in
                try await HTTPClient.shared.execute(request, timeout: .seconds(10))
            }
        }

        init(
            accountId: String,
            apiToken: String,
            executeRequest: @escaping @Sendable (HTTPClientRequest) async throws -> HTTPClientResponse
        ) {
            self.accountId = accountId
            self.apiToken = apiToken
            self.executeRequest = executeRequest
        }

        public func bootstrap(with context: Context) async throws {
            _ = try await upsertNamespace()
        }

        public func putItem<T: HomeProviderItem>(_ item: T, fileName: String, with context: Context) async throws {
            let namespace = try await upsertNamespace().id
            let value = NamespaceValue(value: item)
            let key = contextualFileName(fileName, with: context)
            var request = HTTPClientRequest(
                url: "\(baseURL)/storage/kv/namespaces/\(namespace)/values/\(key)"
            )
            request.method = .PUT
            request.headers.add(name: "Content-Type", value: "application/json")
            request.headers.add(name: "Authorization", value: "Bearer \(apiToken)")
            request.body = try .bytes(JSONEncoder().encode(value))
            _ = try await checkedResponse(for: request)
        }

        public func getItem<T: HomeProviderItem>(fileName: String, with context: Context) async throws -> T {
            let namespace = try await upsertNamespace().id
            let key = contextualFileName(fileName, with: context)
            var request = HTTPClientRequest(
                url: "\(baseURL)/storage/kv/namespaces/\(namespace)/values/\(key)"
            )
            request.method = .GET
            request.headers.add(name: "Authorization", value: "Bearer \(apiToken)")
            let response = try await checkedResponse(for: request, readingItem: true)
            let bytes = try await response.body.collect(upTo: 16 * 1024 * 1024)
            let data = Data(bytes.readableBytesView)
            return try JSONDecoder().decode(NamespaceValue<T>.self, from: data).value
        }

        public func isItemNotFoundError(_ error: any Swift.Error) -> Bool {
            if case Error.itemNotFound = error {
                return true
            }
            return false
        }

        private func checkedResponse(for request: HTTPClientRequest, readingItem: Bool = false) async throws
            -> HTTPClientResponse
        {
            let response = try await executeRequest(request)
            if readingItem, response.status == .notFound {
                throw Error.itemNotFound
            }
            guard (200..<300).contains(response.status.code) else {
                throw Error.httpFailure(status: response.status.code)
            }
            return response
        }
    }
}

extension Cloudflare.Home {
    private struct APIResponse<T: Decodable>: Decodable {
        let success: Bool
        let result: T
    }
}

extension Cloudflare.Home {
    private struct Namespace: Decodable {
        let id: String
        let title: String
    }

    private struct NamespaceValue<T: Codable>: Codable {
        let value: T
    }

    private func upsertNamespace() async throws -> Namespace {
        // Safely return cached namespace if available
        if let namespace = namespaceQueue.sync(execute: { self.namespace }) {
            return namespace
        }

        // Safely lookup an existing namespace
        let namespaces = try await listNamespaces().result
        if let namespace = namespaces.first(where: { $0.title == namespaceName }) {
            return namespaceQueue.sync {
                self.namespace = namespace
                return namespace
            }
        }

        // Safely create a new namespace
        let namespace = try await createNamespace().result
        return namespaceQueue.sync {
            self.namespace = namespace
            return namespace
        }
    }

    private func createNamespace() async throws -> APIResponse<Namespace> {
        var request = HTTPClientRequest(
            url: "\(baseURL)/storage/kv/namespaces"
        )
        request.method = .POST
        request.headers.add(name: "Content-Type", value: "application/json")
        request.headers.add(name: "Authorization", value: "Bearer \(apiToken)")
        request.body = try .bytes(JSONEncoder().encode(["title": namespaceName]))
        let response = try await checkedResponse(for: request)
        let bytes = try await response.body.collect(upTo: 1024 * 1024)
        let data = Data(bytes.readableBytesView)
        return try JSONDecoder().decode(APIResponse<Namespace>.self, from: data)
    }

    private func listNamespaces() async throws -> APIResponse<[Namespace]> {
        var request = HTTPClientRequest(
            url: "\(baseURL)/storage/kv/namespaces"
        )
        request.method = .GET
        request.headers.add(name: "Authorization", value: "Bearer \(apiToken)")
        let response = try await checkedResponse(for: request)
        let bytes = try await response.body.collect(upTo: 1024 * 1024)
        let data = Data(bytes.readableBytesView)
        return try JSONDecoder().decode(APIResponse<[Namespace]>.self, from: data)
    }
}

extension HomeProvider where Self == Cloudflare.Home {
    public static func cloudflare(accountId: String, apiToken: String) -> Self {
        .init(accountId: accountId, apiToken: apiToken)
    }
}
