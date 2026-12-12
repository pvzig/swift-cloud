import CloudDigitalOcean
import Testing

@testable import CloudCore

struct RegistrySharingTests {
    @Test func registryAndDerivedCredentialsHaveOneOwner() {
        let context = Context(
            stage: "test", project: ProjectTests.TestProject(), package: .init(name: "app"),
            store: .init(), builder: .init()
        )
        let first = DigitalOcean.ContainerRegistry.shared(context: context)
        let second = DigitalOcean.ContainerRegistry.shared(context: context)
        #expect(first.credentials.id.description == second.credentials.id.description)
        #expect(context.store.resources.filter { $0.type == "digitalocean:ContainerRegistry" }.count == 1)
        #expect(
            context.store.resources.filter { $0.type == "digitalocean:ContainerRegistryDockerCredentials" }.count == 1)
    }
}
