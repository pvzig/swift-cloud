import Foundation
import Testing

@testable import CloudCore

struct WorkspaceMigrationTests {
    private let name = "migration-\(UUID().uuidString)"
    private var legacy: Pulumi.Client { .init(context: name) }
    private var scoped: Pulumi.Client { .init(context: name, stage: "test") }
    private var directory: URL { URL(fileURLWithPath: legacy.workingDirectory, isDirectory: true) }
    private var stageDirectory: URL { URL(fileURLWithPath: scoped.workingDirectory, isDirectory: true) }

    private var project: Pulumi.Project {
        .init(
            name: name, runtime: .yaml, backend: legacy.localProjectBackend(), resources: [:], variables: [:],
            outputs: ["worker2": "first", "worker10": "second", "MixedCase": "third"])
    }

    @Test func movesExistingSettingsAndRetiresGeneratedProject() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        try legacy.writePulumiProject(project)
        let legacySettings = directory.appending(path: "Pulumi.test.yaml")
        let otherStage = directory.appending(path: "Pulumi.other.yaml")
        let settings = Data("encryptionsalt: existing-salt\nconfig:\n  fastly:apiKey: fixture".utf8)
        try settings.write(to: legacySettings)
        try settings.write(to: otherStage)

        try scoped.writePulumiProject(project)
        let migrated = stageDirectory.appending(path: "Pulumi.test.yaml")
        #expect(try Data(contentsOf: migrated) == settings)
        #expect(!FileManager.default.fileExists(atPath: legacySettings.path))
        #expect(!FileManager.default.fileExists(atPath: directory.appending(path: "Pulumi.yaml").path))
        #expect(FileManager.default.fileExists(atPath: stageDirectory.appending(path: "Pulumi.yaml").path))
        #expect(try Data(contentsOf: otherStage) == settings)
    }

    @Test(arguments: [true, false])
    func preservesChangedSettingsFromEarlierCopy(matching: Bool) throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        try legacy.writePulumiProject(project)
        let source = directory.appending(path: "Pulumi.test.yaml")
        let destination = stageDirectory.appending(path: "Pulumi.test.yaml")
        let old = Data("encryptionsalt: old".utf8)
        let current = matching ? old : Data("encryptionsalt: current".utf8)
        try FileManager.default.createDirectory(at: stageDirectory, withIntermediateDirectories: true)
        try old.write(to: source)
        try current.write(to: destination)

        try scoped.writePulumiProject(project)
        #expect(try Data(contentsOf: destination) == current)
        #expect(FileManager.default.fileExists(atPath: source.path) == !matching)
        if !matching { #expect(try Data(contentsOf: source) == old) }
    }

    @Test func migratesTheContentsOfARelativeSettingsLink() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        try legacy.writePulumiProject(project)
        let settings = Data("encryptionsalt: managed".utf8)
        try settings.write(to: directory.appending(path: "managed.yaml"))
        let link = directory.appending(path: "Pulumi.test.yaml")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "managed.yaml")

        try scoped.writePulumiProject(project)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == "managed.yaml")
        #expect(try Data(contentsOf: stageDirectory.appending(path: "Pulumi.test.yaml")) == settings)
    }

    @Test(arguments: ["yaml", "another-project", "another-backend", "customized"])
    func preservesOtherLegacyProjectFiles(kind: String) throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        var previous = project
        switch kind {
        case "another-project": previous.name = "other"
        case "another-backend": previous.backend = .init(url: .local(path: "/another/backend"))
        case "customized": previous.description = "User-authored project"
        default: break
        }
        try legacy.writePulumiProject(previous)
        let shared = directory.appending(path: "Pulumi.yaml")
        if kind == "yaml" { try Data("name: \(name)\nruntime: yaml\n".utf8).write(to: shared) }
        let original = try Data(contentsOf: shared)

        try scoped.writePulumiProject(project)
        #expect(try Data(contentsOf: shared) == original)
    }
}
