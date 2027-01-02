import Foundation
import Testing

@testable import CloudAWS
@testable import CloudCore

struct ComponentTests {
    @Test func twoDistributionsCanCoexist() throws {
        let context = makeContext()
        let web = AWS.CDN(
            "web",
            origins: [.url("https://web.example.com", path: "*"), .url("https://img.example.com", path: "/images/*")],
            context: context)
        _ = AWS.CDN("assets", origins: .url("https://assets.example.com"), context: context)
        let graph = context.store.pulumiResources()
        #expect(graph.values.filter { $0.type == "pulumi:providers:aws" }.count == 1)
        let distributions = graph.values.filter { $0.type == "aws:cloudfront:Distribution" }
        #expect(distributions.count == 2)
        #expect(distributions.allSatisfy { $0.options?.provider?.root == "test-cf" })
        let stored = try #require(context.store.resource(type: web.distribution.type, chosenName: "web"))
        #expect(stored.options?.provider is AWS.Provider)
        #expect(try context.store.pulumiVariables().count == 1)

        let values = try properties(of: web.distribution)
        let standard = try #require(values["defaultCacheBehavior"] as? [String: Any])
        let ordered = try #require((values["orderedCacheBehaviors"] as? [[String: Any]])?.first)
        #expect(standard["pathPattern"] == nil)
        #expect(ordered["pathPattern"] as? String == "/images/*")
        #expect(standard["targetOriginId"] as? String == "origin-default")
        #expect(ordered["targetOriginId"] as? String == "origin-images")
        #expect(standard["cachePolicyId"] as? String == ordered["cachePolicyId"] as? String)
        #expect(standard["allowedMethods"] as? [String] == ordered["allowedMethods"] as? [String])
    }

    @Test func cdnSeparatesProviderConfigurations() throws {
        let context = makeContext()
        let account = AWS.Provider("primary", secretKey: "private-value", region: "us-west-2", context: context)
        let other = AWS.Provider("other", profile: "other-profile", context: context)
        for (name, provider) in [("web", account), ("images", account), ("other-site", other)] {
            _ = AWS.CDN(
                name, origins: .url("https://example.com"),
                options: .provider(provider).protect(), context: context)
        }
        let graph = context.store.pulumiResources()
        #expect(graph["test-web"]?.options?.provider?.root == "test-cf-primary")
        #expect(graph["test-images"]?.options?.provider?.root == "test-cf-primary")
        #expect(graph["test-other-site"]?.options?.provider?.root == "test-cf-other")
        #expect(graph["test-web"]?.options?.protect == true)
        let primary = try #require(context.store.resource(type: "pulumi:providers:aws", chosenName: "cf-primary"))
        let settings = try properties(of: primary)
        #expect(settings["region"] as? String == "us-east-1")
        let reference = try #require(properties(of: account.resource)["secretKey"] as? String)
        #expect(settings["secretKey"] as? String == reference)
        #expect(settings["secretKey"] as? String != "private-value")
        let alternate = try #require(context.store.resource(type: "pulumi:providers:aws", chosenName: "cf-other"))
        #expect(try properties(of: alternate)["profile"] as? String == "other-profile")
        let definitions = try context.store.pulumiVariables()
        let providers = try definitions.values.map { definition in
            let data = try JSONEncoder().encode(definition)
            let variable = try #require(JSONSerialization.jsonObject(with: data) as? [String: [String: Any]])
            let options = try #require(variable["fn::invoke"]?["options"] as? [String: String])
            return try #require(options["provider"])
        }
        #expect(providers.sorted() == ["${test-cf-other}", "${test-cf-primary}"])
    }

    @Test func cdnUsesExplicitContext() throws {
        let explicit = makeContext(stage: "explicit")
        let outer = makeContext(stage: "outer")
        Context.$current.withValue(outer) {
            _ = AWS.CDN(
                "web", origins: .url("https://web.example.com"),
                domainName: .init(hostname: "www.example.com", dns: .aws(zoneName: "example.com")),
                context: explicit)
        }
        #expect(outer.store.resources.isEmpty)
        #expect(outer.store.variables.isEmpty)
        let graph = explicit.store.pulumiResources()
        #expect(graph["explicit-cf"]?.type == "pulumi:providers:aws")
        #expect(graph.values.filter { $0.type == "aws:route53:Record" }.count == 2)
        #expect(graph.values.first { $0.type == "aws:acm:Certificate" }?.options?.provider?.root == "explicit-cf")
        let definitions = try explicit.store.pulumiVariables()
        #expect(definitions.keys.contains { $0.hasSuffix("origin-request-policy") })
        #expect(definitions.keys.allSatisfy { $0.hasPrefix("explicit-") })
    }

    @Test func expressBucketReferencesItsOwnStage() throws {
        let first = makeContext(stage: "one")
        let second = makeContext(stage: "two")
        let bucket = Context.$current.withValue(first) {
            _ = AWS.ExpressBucket("files")
            _ = AWS.ExpressBucket("extra", context: second)
            return AWS.ExpressBucket("files", context: second)
        }
        #expect(bucket.availabilityZoneId.description == #"${two-s3-express-azs.us-east-1[0]}"#)
        #expect(bucket.name.description.contains("${two-files-suffix.result}"))
        #expect(first.store.variables.keys.sorted() == ["one-s3-express-azs"])
        #expect(second.store.variables["two-s3-express-azs"]?.count == 1)
        #expect(try second.store.pulumiVariables().keys.sorted() == ["two-s3-express-azs"])
        #expect(second.store.resources.filter { $0.type == "random:RandomString" }.count == 2)
        #expect(bucket.hostname.description.contains("${two-files-arn.region}"))
        #expect(second.store.variables["two-files-arn"] != nil)
    }

    @Test("Database links and cluster inputs agree", arguments: [AWS.SQLDatabase.Engine.postgres(), .mysql()])
    func databaseDefaultsMatchTheLink(engine: AWS.SQLDatabase.Engine) throws {
        for stage in ["test", "5-fix/orders", String(repeating: "x", count: 80)] {
            let context = makeContext(stage: stage)
            let database = AWS.SQLDatabase(
                "data", engine: engine, vpc: .private(.default(context: context)), context: context)
            let cluster = try properties(of: database.cluster)
            let resolved = try #require(cluster["databaseName"] as? String)
            let identifier = try #require(cluster["clusterIdentifier"] as? String)
            if stage == "test" {
                #expect(resolved == "test")
                #expect(identifier == "test-data")
            }
            #expect(identifier.first?.isLetter == true && identifier.count <= 63)
            #expect(!identifier.contains("--"))
            #expect(resolved.wholeMatch(of: /[a-z][a-z0-9]{0,62}/) != nil)
            #expect(database.databaseName == resolved)
            #expect(database.url.description.hasSuffix("/" + resolved))
            #expect(database.properties?.properties["databaseName"]?.description == resolved)
            #expect(database.instances.map(\.chosenName) == ["data-instance-1", "data-instance-2"])
            for instance in database.instances {
                #expect(try properties(of: instance)["clusterIdentifier"] as? String == identifier)
                #expect(instance.pulumiDefinition.options?.dependsOn?.map(\.root) == [database.cluster.internalName])
            }
        }
        let context = makeContext()
        let custom = AWS.SQLDatabase(
            "data", engine: engine, databaseName: "Billing1", vpc: .private(.default(context: context)),
            context: context)
        #expect(try properties(of: custom.cluster)["databaseName"] as? String == "Billing1")
    }
}
