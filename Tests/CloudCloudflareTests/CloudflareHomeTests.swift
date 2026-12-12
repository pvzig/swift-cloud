import Testing

@testable import CloudCloudflare
@testable import CloudCore

@Suite("Cloudflare home")
struct CloudflareHomeTests {
    private struct ProjectFixture: Project {
        func build() async throws -> Outputs { [:] }
    }

    private struct Item: HomeProviderItem {
        let value: String
    }

    private let context = Context(
        stage: "test", project: ProjectFixture(), package: .init(name: "app"),
        store: .init(), builder: .init()
    )

    @Test("Only an item read can interpret a 404 as an absent item")
    func missingItem() async throws {
        let home = Cloudflare.Home(accountId: "account", apiToken: "token") { request in
            if request.url.hasSuffix("/namespaces") {
                return .init(
                    status: .ok,
                    body: .bytes(
                        .init(string: #"{"success":true,"result":[{"id":"ns","title":"swift-cloud-assets"}]}"#)))
            }
            return .init(status: .notFound)
        }

        await #expect(throws: Cloudflare.Home.Error.itemNotFound) {
            let _: Item = try await home.getItem(fileName: "state", with: context)
        }
        #expect(home.isItemNotFoundError(Cloudflare.Home.Error.itemNotFound))
        await #expect(throws: Cloudflare.Home.Error.httpFailure(status: 404)) {
            try await home.putItem(Item(value: "state"), fileName: "state", with: context)
        }
    }

    @Test("A rejected Workers KV write cannot return a newly generated passphrase", arguments: [403, 429, 500])
    func rejectedPassphraseWrite(status: Int) async throws {
        let home = Cloudflare.Home(accountId: "account", apiToken: "token") { request in
            if request.url.hasSuffix("/namespaces") {
                return .init(
                    status: .ok,
                    body: .bytes(
                        .init(string: #"{"success":true,"result":[{"id":"ns","title":"swift-cloud-assets"}]}"#)))
            }
            #expect(request.url.hasSuffix("/values/app/test/passphrase.json"))
            if request.method == .GET {
                return .init(status: .notFound)
            }
            #expect(request.method == .PUT)
            return .init(status: .init(statusCode: status))
        }

        let failure = Cloudflare.Home.Error.httpFailure(status: UInt(status))
        await #expect(throws: failure) {
            try await home.passphrase(with: context)
        }
        #expect(!home.isItemNotFoundError(failure))
    }
}
