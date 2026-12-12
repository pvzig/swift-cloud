import CloudDigitalOcean
import CloudFastly
import Foundation
import Testing

@testable import CloudCore

@Suite("Provider credential storage")
struct ProviderCredentialTests {
    private struct ProjectFixture: DigitalOceanProject {
        var providers: [Provider] { [.digitalocean(token: "fixture-default")] }
        func build() async throws -> Outputs { [:] }
    }

    @Test("Named providers and registry auth reference encrypted stack configuration")
    func namedAndRegistryCredentials() throws {
        let context = Context(
            stage: "test", project: ProjectFixture(), package: .init(name: "app"),
            store: .init(), builder: .init()
        )
        try Context.$current.withValue(context) {
            _ = Fastly.Provider("edge", apiKey: "fixture-fastly")
            let account = DigitalOcean.Provider("alternate", token: "fixture-named")
            let project = DigitalOcean.Project("project")
            _ = DigitalOcean.App("main", project: project, targetName: "Main", registryName: "images")
            _ = DigitalOcean.App(
                "second", project: project, targetName: "Main", registryName: "images", options: .provider(account))

            let secrets = context.store.projectSecrets
            #expect(Set(secrets.values) == ["fixture-fastly", "fixture-default", "fixture-named"])
            let definitions = try #require(context.store.projectSecretDefinitions)
            #expect(Set(definitions.keys) == Set(secrets.keys))
            #expect(definitions.values.allSatisfy { $0.secret == true && $0.default == nil })
            let yaml = Pulumi.Project(
                name: "app", runtime: .yaml, config: definitions, resources: context.store.pulumiResources())
            let program = String(decoding: try JSONEncoder().encode(yaml), as: UTF8.self)
            for (key, value) in secrets {
                #expect(!program.contains(value))
                #expect(program.contains("${\(key)}"))
            }

            for (app, expected) in [("main", "fixture-default"), ("second", "fixture-named")] {
                let image = try #require(
                    context.store.resource(type: "docker-build:Image", chosenName: "test-\(app)-repo"))
                let bytes = try JSONEncoder().encode(image.properties)
                let properties = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
                let registry = try #require((properties["registries"] as? [[String: String]])?.first)
                let key = try #require(secrets.first(where: { $0.value == expected })?.key)
                #expect(registry["username"] == "${\(key)}")
                #expect(registry["password"] == "${\(key)}")
                #expect(image.options?.provider == nil)
            }
        }
    }
}
