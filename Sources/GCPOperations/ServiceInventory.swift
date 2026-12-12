import GoogleCloudRunV2

/// Collects every response page before displaying an inventory so a failed page
/// is never presented as a successful, complete list of deployed services.
struct ServiceInventory: Sendable {
    let client: any GoogleCloudRunV2.Clients.ServicesProtocol

    func services(parent: String) async throws -> [GoogleCloudRunV2.Service] {
        var services: [GoogleCloudRunV2.Service] = []
        var pageToken = ""
        repeat {
            try _Concurrency.Task.checkCancellation()
            let response = try await client.listServices(
                request: .init().with {
                    $0.parent = parent
                    $0.pageToken = pageToken
                }, options: .init()
            )
            guard response.unreachable.isEmpty else {
                throw ServiceInventoryError.incomplete(response.unreachable)
            }
            services.append(contentsOf: response.services)
            pageToken = response.nextPageToken
        } while !pageToken.isEmpty
        return services
    }
}
