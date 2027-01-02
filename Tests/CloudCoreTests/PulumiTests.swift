import Foundation
import Testing

@testable import CloudCore

@Suite("Pulumi Tests")
struct PulumiTests {
    @Test("Stack outputs survive a provider lookup without lifecycle timestamps")
    func externalResource() throws {
        let export = #"""
            {
              "version": 3,
              "deployment": {
                "resources": [
                  {
                    "urn": "urn:pulumi:test::app::pulumi:pulumi:Stack::app-test",
                    "type": "pulumi:pulumi:Stack",
                    "created": "2026-12-29T16:39:22.123456Z",
                    "modified": "2026-12-29T16:40:02.987654Z",
                    "outputs": {"zone": "example.test."}
                  },
                  {
                    "urn": "urn:pulumi:test::app::gcp:dns/managedZone:ManagedZone::zone",
                    "type": "gcp:dns/managedZone:ManagedZone",
                    "external": true
                  }
                ]
              }
            }
            """#
        let decoder = JSONDecoder()
        decoder.configureISO8601DateDecoding()
        let stack = try decoder.decode(Pulumi.Stack.self, from: Data(export.utf8))
        let root = try #require(stack.stackResource())
        #expect(root.outputs?["zone"]?.value as? String == "example.test.")
        #expect(root.created != nil && root.modified != nil)
        let zone = try #require(stack.deployment.resources.last)
        #expect(zone.created == nil && zone.modified == nil)
    }

    @Test(
        "Install the published Pulumi CLI",
        .enabled(if: ProcessInfo.processInfo.environment["SWIFT_CLOUD_TEST_PULUMI_INSTALL"] == "1")
    )
    func setupPulumi() async throws {
        let client = Pulumi.Client(context: "test-install-\(UUID())")
        try await client.setup()
        try Files.createDirectory(atPath: client.workingDirectory)
        defer { try? Files.removeDirectory(atPath: client.workingDirectory) }
        let version = try await client.invoke(command: "version")
        #expect(version.trimmingCharacters(in: .whitespacesAndNewlines) == client.version)
    }

    @Test("Pulumi preserves PATH for credential helpers and ignores ambient plugins")
    func environmentPath() {
        let client = Pulumi.Client(context: "testing")
        let path = "/opt/homebrew/share/google-cloud-sdk/bin:/usr/bin:/bin"
        let environment = client.environment(base: ["PATH": path])

        #expect(environment["PATH"] == path)
        #expect(environment["PULUMI_IGNORE_AMBIENT_PLUGINS"] == "true")
        #expect(environment["PULUMI_SKIP_UPDATE_CHECK"] == "true")
    }
}
