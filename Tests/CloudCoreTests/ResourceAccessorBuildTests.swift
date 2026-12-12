import Foundation
import Testing

@testable import CloudCore

struct ResourceAccessorBuildTests {
    @Test func localPackageCompilesTheCurrentGeneratedAccessors() async throws {
        let files = FileManager.default
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        let repository = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let library = root.appending(path: "library")
        let consumer = root.appending(path: "consumer")
        try files.createDirectory(at: library.appending(path: "Sources"), withIntermediateDirectories: true)
        try files.createDirectory(at: consumer.appending(path: "Sources/App"), withIntermediateDirectories: true)
        try files.copyItem(
            at: repository.appending(path: "Sources/CloudSDK"), to: library.appending(path: "Sources/CloudSDK"))
        try files.copyItem(at: repository.appending(path: "Plugins"), to: library.appending(path: "Plugins"))
        try """
        // swift-tools-version: 6.3
        import PackageDescription
        let package = Package(
            name: "library", platforms: [.macOS(.v26)],
            products: [.library(name: "CloudSDK", targets: ["CloudSDK"])],
            targets: [
                .target(name: "CloudSDK", exclude: ["_Resources"], plugins: ["ResourceAccessors"]),
                .plugin(name: "ResourceAccessors", capability: .buildTool())
            ])
        """.write(to: library.appending(path: "Package.swift"), atomically: true, encoding: .utf8)
        try """
        // swift-tools-version: 6.3
        import PackageDescription
        let package = Package(
            name: "consumer", platforms: [.macOS(.v26)],
            dependencies: [.package(path: "../library")],
            targets: [.executableTarget(name: "App", dependencies: [.product(name: "CloudSDK", package: "library")])])
        """.write(to: consumer.appending(path: "Package.swift"), atomically: true, encoding: .utf8)
        try "import CloudSDK\nprint(Cloud.Resource._2026Assets.class)".write(
            to: consumer.appending(path: "Sources/App/main.swift"), atomically: true, encoding: .utf8)
        // Old checkouts could contain generated source. It must no longer participate in the build.
        try "#error(\"obsolete SDK accessors compiled\")".write(
            to: library.appending(path: "Sources/CloudSDK/_Resources/Stale.swift"), atomically: true, encoding: .utf8)
        let input = consumer.appending(path: SDKResources.relativeDirectory).appending(path: SDKResources.filename)
        let bucket = LinkProperties(type: "bucket", name: "2026-assets", properties: ["class": ""])
        let secret = LinkProperties(type: "secret", name: "2026-assets", properties: ["class": ""])
        var environment = ProcessInfo.processInfo.environment
        environment["BUCKET_2026_ASSETS_CLASS"] = "bucket"
        environment["SECRET_2026_ASSETS_CLASS"] = "secret"
        environment[SDKResources.environmentKey] = input.path

        func run(_ environment: [String: String]) async throws -> String {
            let result = try await shellOut(
                to: .name("swift"), arguments: ["run", "--build-system", "native", "App"],
                workingDirectory: consumer.path, environment: environment)
            return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let cloud = LinkProperties(type: "bucket", name: "cloud", properties: ["Cloud": ""])
        try SDKResources.write([bucket, cloud], to: input)
        #expect(try await run(environment) == "bucket")
        try SDKResources.write([secret, cloud], to: input)
        #expect(try await run(environment) == "secret")
        environment.removeValue(forKey: SDKResources.environmentKey)
        #expect(try await run(environment) == "secret")
        try files.removeItem(at: consumer.appending(path: ".build"))
        #expect(try await run(environment) == "secret")
    }
}
