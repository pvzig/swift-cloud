import Foundation
import Testing

@testable import CloudCore

@Suite("Generated CloudSDK resource accessors")
struct SDKResourcesTests {
    @Test func swiftIdentifiersPreserveExistingAccessorsAndHandlePunctuation() throws {
        let link = LinkProperties(
            type: "bucket", name: "2026-assets",
            properties: [
                "displayName": "", "class": "", "api-key": "",
            ])
        let source = try SDKResources.source(for: [link])
        #expect(source.contains("public enum `_2026Assets`"))
        #expect(
            source.contains("public static let `displayName` = \"BUCKET_2026_ASSETS_DISPLAY_NAME\".linkedResourceValue")
        )
        #expect(source.contains("public static let `class` = \"BUCKET_2026_ASSETS_CLASS\".linkedResourceValue"))
        #expect(source.contains("public static let `apiKey` = \"BUCKET_2026_ASSETS_API_KEY\".linkedResourceValue"))
    }

    @Test func collisionsFailBeforeReplacingAccessors() throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let bucket = LinkProperties(type: "bucket", name: "assets", properties: ["name": ""])
        let secret = LinkProperties(type: "secret", name: "Assets", properties: ["name": ""])
        let file = directory.appending(path: "Resources.swift")
        try SDKResources.write([bucket], to: file)
        #expect(throws: SDKResources.GenerationError.duplicateIdentifier("Assets")) {
            try SDKResources.write([bucket, secret], to: file)
        }
        let output = try String(contentsOf: file, encoding: .utf8)
        let expected = try SDKResources.source(for: [bucket])
        #expect(output == expected)
        let aliases = LinkProperties(type: "bucket", name: "assets", properties: ["api-key": "", "apiKey": ""])
        #expect(throws: SDKResources.GenerationError.duplicateIdentifier("Assets.apiKey")) {
            try SDKResources.source(for: [aliases])
        }
    }

    @Test func conflictingBindingKeysCannotSilentlyOverwrite() {
        let aliases = LinkProperties(type: "demo", name: "app", properties: ["apiKey": "one", "api_key": "two"])
        let conflict = SDKResources.GenerationError.duplicateEnvironmentKey("DEMO_APP_API_KEY")
        #expect(throws: conflict) { try aliases.environmentVariables() }
        #expect(throws: conflict) { try SDKResources.source(for: [aliases]) }

        let first = LinkProperties(type: "demo", name: "app", properties: ["apiKey": "one"])
        let second = LinkProperties(type: "demo", name: "app-api", properties: ["key": "two"])
        #expect(throws: conflict) { try SDKResources.source(for: [first, second]) }
    }
}
