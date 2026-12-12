import ArgumentParser
import GoogleCloudRunV2

struct ServicesCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "services", abstract: "List deployed Cloud Run services.")
    @OptionGroup var location: LocationOptions

    func run() async throws {
        let inventory = ServiceInventory(client: try ServicesClient(location.clientOptions))
        for service in try await inventory.services(parent: location.parent) {
            print("\(service.name)\t\(service.uri)")
        }
    }
}
