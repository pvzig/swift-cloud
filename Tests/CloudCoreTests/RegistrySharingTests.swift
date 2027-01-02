import CloudDigitalOcean
import Testing

@testable import CloudCore

struct RegistrySharingTests {
    @Test(arguments: [false, true])
    func registryAndDerivedCredentialsHaveOneOwner(explicitProvider: Bool) {
        let context = makeContext(stage: "test", packageName: "app")
        let options: Resource.Options? =
            explicitProvider ? .provider(DigitalOcean.Provider("other", token: "other-token", context: context)) : nil
        let first = DigitalOcean.ContainerRegistry.shared(options: options, context: context)
        let second = DigitalOcean.ContainerRegistry.shared(options: options, context: context)
        if explicitProvider {
            #expect(context.project.digitalOceanToken(options: second.resource.options) == "other-token")
        }
        #expect(first.credentials.id.description == second.credentials.id.description)
        #expect(context.store.resources.filter { $0.type == "digitalocean:ContainerRegistry" }.count == 1)
        #expect(
            context.store.resources.filter { $0.type == "digitalocean:ContainerRegistryDockerCredentials" }.count == 1)
    }
}
