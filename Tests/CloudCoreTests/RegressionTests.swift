import CloudFastly
import Foundation
import Synchronization
import Testing

@testable import CloudCore

@Suite("Core regressions")
struct CoreRegressionTests {
    @Test("Literal text is escaped for Pulumi YAML while declared references are kept")
    func escapeLiteral() {
        let context = makeContext()
        let bucket = Resource(name: "assets", type: "test:Bucket", properties: nil, options: nil, context: context)
        let lookup = Variable<String>(
            name: "zone", definition: ["fn::invoke": [:] as [String: String]], context: context)

        #expect(Pulumi.escapeLiteral("plain text", in: context) == "plain text")
        #expect(Pulumi.escapeLiteral("echo ${HOME}", in: context) == "echo $${HOME}")
        #expect(Pulumi.escapeLiteral("pid $$ and $5", in: context) == "pid $$$$ and $5")
        #expect(Pulumi.escapeLiteral("gs://\(bucket.name)/x", in: context) == "gs://${testing-assets.name}/x")
        #expect(Pulumi.escapeLiteral("\(lookup.output)", in: context) == "${testing-zone}")
        #expect(Pulumi.escapeLiteral("${testing-assets[\"key\"]}", in: context) == "${testing-assets[\"key\"]}")
        #expect(Pulumi.escapeLiteral("unterminated ${", in: context) == "unterminated $${")
        #expect(Pulumi.escapeLiteral("trailing $", in: context) == "trailing $")
    }

    @Test(
        "Both environment lists use the same normalized key order and collision policy",
        arguments: [Environment.EncodingShape.keyValueList, .nameValueList])
    func deterministicEnvironment(shape: Environment.EncodingShape) throws {
        let context = makeContext()
        let environment = Environment(
            ["z-last": "last", "api-key": "dash", "api_key": "underscore", "API KEY": "space"],
            shape: shape, context: context)
        environment["a-first"] = "first"
        let rows = try JSONDecoder().decode([[String: String]].self, from: JSONEncoder().encode(environment))
        let label = shape == .keyValueList ? "key" : "name"
        #expect(rows.compactMap { $0[label] } == ["API_KEY", "A_FIRST", "Z_LAST"])
        #expect(rows.compactMap { $0["value"] } == ["underscore", "first", "last"])
    }

    @Test("Swift 6.4 refuses to build for an Amazon Linux 2 runtime")
    func amazonLinux2Runtime() throws {
        let current = try Builder.amazonLinuxImageName(swiftVersion: "6.4", runsOnAmazonLinux2: false)
        #expect(current == "swift:6.4-amazonlinux2023")
        let previous = try Builder.amazonLinuxImageName(swiftVersion: "6.3", runsOnAmazonLinux2: true)
        #expect(previous == "swift:6.3-amazonlinux2")
        #expect(throws: Builder.BuildError.self) {
            _ = try Builder.amazonLinuxImageName(swiftVersion: "6.4", runsOnAmazonLinux2: true)
        }
    }

    @Test("Provider configuration is batched into set-all and rm-all")
    func batchedConfiguration() {
        let provider = Provider(
            plugin: .gcp,
            settings: [
                "project": .plaintext("example"), "region": .plaintext("us-east1"), "zone": .plaintext(nil),
                "opaque": .secret("test"),
            ]
        )
        let (set, remove) = Pulumi.Client(context: "testing").configurationArguments(provider)
        #expect(
            set == [
                "--secret", "gcp:opaque=test", "--plaintext", "gcp:project=example", "--plaintext",
                "gcp:region=us-east1",
            ])
        #expect(remove == ["gcp:zone"])
    }

    @Test("Fastly API credentials are encrypted in the Pulumi stack configuration")
    func fastlyCredential() {
        let client = Pulumi.Client(context: "testing")
        let (set, _) = client.configurationArguments(.fastly(apiKey: "test-value"))
        #expect(set == ["--secret", "fastly:apiKey=test-value"])
        #expect(client.configurationArguments(.fastly()).remove == ["fastly:apiKey"])
    }

    @Test("Overlapping operations own their warnings and can finish out of order")
    func overlappingSpinners() {
        let first = UI.spinner(label: "First")
        first.push("warning: one")
        let second = UI.spinner(label: "Second")
        first.push("warning: still first")
        first.stop()
        first.stop()
        first.push("warning: already stopped")
        second.push("warning: two")
        second.stop()
        #expect(first.warnings == ["warning: one", "warning: still first"])
        #expect(second.warnings == ["warning: two"])
    }

    @Test("Installed plugins are detected from the Pulumi home")
    func installedPlugins() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "pulumi-home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let client = Pulumi.Client(context: "testing")
        let environment = ["PULUMI_HOME": home.path]
        let pluginPath = home.appending(path: "plugins/resource-gcp-v\(Pulumi.Plugin.gcp.version)")

        #expect(client.isInstalled(.gcp, environment: environment) == false)
        try FileManager.default.createDirectory(at: pluginPath, withIntermediateDirectories: true)
        #expect(client.isInstalled(.gcp, environment: environment))
        // An interrupted install leaves a .partial marker and must be retried.
        FileManager.default.createFile(atPath: pluginPath.path + ".partial", contents: nil)
        #expect(client.isInstalled(.gcp, environment: environment) == false)
    }

    @Test("Dockerfile ignore files send only build products")
    func dockerIgnore() {
        let ignore = Docker.Dockerfile.ignoreAllExceptBuildProducts(
            targetName: "App",
            swiftBuildDirectory: "x86_64-unknown-linux-gnu"
        )
        #expect(ignore.split(separator: "\n").first == "*")
        #expect(ignore.contains("!.build/x86_64-unknown-linux-gnu/release/App\n"))
        #expect(ignore.contains("!Public\n"))
    }

    @Test("Native and Docker commands build the layout used by packaging")
    func nativeBuildSystem() async throws {
        let commands = Mutex<[String]>([])
        let builder = Builder { executable, arguments, _, _ in
            if executable == "swift", arguments == ["--version"] { return "Swift version 6.4" }
            commands.withLock { $0.append(executable) }
            let product = try #require(arguments.firstIndex(of: "--product"))
            #expect(Array(arguments[product...].prefix(4)) == ["--product", "App", "--build-system", "native"])
            if executable == "docker" {
                #expect(arguments.starts(with: ["run", "--platform", "linux/amd64"]))
                #expect(arguments.contains { $0.contains(#"swift "$@""#) })
                #expect(arguments.contains("--static-swift-stdlib"))
            } else {
                #expect(executable == "swift")
                #expect(arguments.starts(with: ["build", "-c", "release"]))
                #expect(arguments.suffix(2) == ["--swift-sdk", "aarch64-swift-linux-musl"])
            }
            return ""
        }
        try await builder.buildStaticLinux(targetName: "App", architecture: .arm64)
        try await builder.buildUbuntu(targetName: "App", architecture: .x86)
        #expect(commands.withLock { $0 } == ["swift", "docker"])
    }

    @Test("Builds scheduled under one key run once")
    func keyedBuilds() {
        let store = Store()
        store.build(key: "app") { _ in }
        store.build(key: "app") { _ in }
        store.build(key: "worker") { _ in }
        #expect(store.builds.count == 2)
    }

    @Test("Resources with different types cannot share a logical name")
    func logicalNameCollision() async {
        await #expect(processExitsWith: .failure) {
            let context = makeContext()
            _ = Resource(name: "main", type: "test:Network", properties: nil, options: nil, context: context)
            _ = Resource(name: "main", type: "test:Database", properties: nil, options: nil, context: context)
        }
    }

    @Test("Repeated lookup returns the single registered resource")
    func sameResourceTwice() {
        let context = makeContext()
        _ = Resource.lookup(type: "test:Zone", id: "zone", context: context)
        _ = Resource.lookup(type: "test:Zone", id: "zone", context: context)
        #expect(context.store.resources.count == 1)
    }
}
