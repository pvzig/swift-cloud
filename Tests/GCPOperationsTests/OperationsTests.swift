import GoogleCloudRunV2
import GoogleGax
import Testing

@testable import GCPOperations

@Suite("Cloud Run operations")
struct OperationsTests {
    @Test("Job arguments retain their explicit project and region")
    func jobArguments() throws {
        let command = try #require(
            GCPOperations.parseAsRoot([
                "run-job", "worker", "--project", "other-project", "--region", "us-east1", "--wait",
            ])
                as? RunJobCommand
        )
        #expect(command.options.name == "projects/other-project/locations/us-east1/jobs/worker")
        #expect(command.wait)
    }

    @Test(
        "Resource identifiers cannot smuggle a different path",
        arguments: ["", "../other", "projects/other", "-", "a b"])
    func invalidIdentifiers(identifier: String) {
        #expect(throws: (any Error).self) {
            try GCPOperations.parseAsRoot(["job", identifier, "--project", "example", "--region", "us-east1"])
        }
    }

    @Test("Inventory follows pagination and preserves the selected parent")
    func paginatedInventory() async throws {
        let client = InventoryClient()
        let services = try await ServiceInventory(client: client).services(
            parent: "projects/example/locations/us-east1")
        #expect(services.map(\.name) == ["first", "second"])
        #expect(
            await client.requests.map(\.parent) == Array(repeating: "projects/example/locations/us-east1", count: 2))
        #expect(await client.requests.map(\.pageToken) == ["", "next"])
    }

    @Test("A later page failure cannot masquerade as complete inventory")
    func laterPageFailure() async {
        let client = InventoryClient(failSecondPage: true)
        await #expect(throws: InventoryFailure.self) {
            try await ServiceInventory(client: client).services(parent: "projects/example/locations/us-east1")
        }
    }

    @Test("Unreachable locations cannot masquerade as complete inventory")
    func incompleteInventory() async {
        let client = InventoryClient(unreachable: ["us-east1"])
        await #expect(throws: ServiceInventoryError.incomplete(["us-east1"])) {
            try await ServiceInventory(client: client).services(parent: "projects/example/locations/-")
        }
    }
}
