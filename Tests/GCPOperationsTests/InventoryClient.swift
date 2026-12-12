import GoogleCloudRunV2
import GoogleGax

actor InventoryClient: GoogleCloudRunV2.Clients.ServicesProtocol {
    let failSecondPage: Bool
    let unreachable: [String]
    var requests: [ListServicesRequest] = []

    init(failSecondPage: Bool = false, unreachable: [String] = []) {
        self.failSecondPage = failSecondPage
        self.unreachable = unreachable
    }

    func listServices(request: ListServicesRequest, options: RequestOptions) async throws -> ListServicesResponse {
        requests.append(request)
        if request.pageToken.isEmpty {
            return .init().with {
                $0.services = [.init().with { $0.name = "first" }]
                $0.nextPageToken = "next"
                $0.unreachable = unreachable
            }
        }
        if failSecondPage { throw InventoryFailure() }
        return .init().with { $0.services = [.init().with { $0.name = "second" }] }
    }
}
