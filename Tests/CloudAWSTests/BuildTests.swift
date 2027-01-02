import Foundation
import Synchronization
import Testing

@testable import CloudAWS
@testable import CloudCore

struct BuildTests {
    private final class Recorder: Sendable {
        let commands = Mutex([[String]]())

        func builder(in directory: URL) -> Builder {
            Builder(assetsDirectory: directory.path) { executable, arguments, _, _ in
                if executable == "swift", arguments == ["--version"] { return "Swift version 6.4" }
                self.commands.withLock { $0.append([executable] + arguments) }
                return ""
            }
        }
    }

    @Test("The image, Dockerfile, compiler and ECS agree on CPU", arguments: Architecture.allCases)
    func imageArchitectureMatchesTask(architecture: Architecture) async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let recorder = Recorder()
        let context = makeContext(builder: recorder.builder(in: root))
        let server = AWS.WebServer("web", targetName: "Server", architecture: architecture, context: context)
        _ = AWS.WebServer(
            "admin", targetName: "Server", architecture: architecture, arguments: ["admin"], context: context)
        let service = try properties(of: server.service)
        let task = try #require(service["taskDefinitionArgs"] as? [String: Any])
        let platform = try #require(task["runtimePlatform"] as? [String: String])
        #expect(platform["cpuArchitecture"] == architecture.ecsArchitecture)
        let image = try properties(of: server.dockerImage.resource)
        let expected = architecture == .arm64 ? "linux/arm64" : "linux/amd64"
        #expect(image["platform"] as? String == expected)

        try await context.prepareAssets()
        let web = try String(contentsOf: root.appending(path: "Dockerfile.web"), encoding: .utf8)
        let admin = try String(contentsOf: root.appending(path: "Dockerfile.admin"), encoding: .utf8)
        #expect(web.contains("COPY ./.build/\(architecture.swiftBuildLinuxDirectory)/release/Server ."))
        #expect(web.contains(#"CMD ["--hostname", "0.0.0.0", "--port", "8080"]"#))
        #expect(admin.contains(#"CMD ["admin"]"#))
        for build in context.store.builds { try await build(context) }
        let commands = recorder.commands.withLock { $0 }
        #expect(commands.count == 1)
        #expect(commands.first?.prefix(4) == ["docker", "run", "--platform", expected])
    }

    @Test("Identical Lambda products compile once while different flags keep their own files")
    func imageBuilds() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let recorder = Recorder()
        let context = makeContext(builder: recorder.builder(in: root))
        for name in ["reader", "writer", "stripped"] {
            _ = AWS.Function(
                name, targetName: "Worker", packageType: .image,
                buildOptions: name == "stripped" ? [.stripSymbols] : [], context: context)
        }
        try await context.prepareAssets()
        for build in context.store.builds { try await build(context) }
        let commands = recorder.commands.withLock { $0 }
        #expect(commands.count == 2)
        #expect(commands.filter { $0.contains("-s") }.count == 1)
        let dockerfiles = try ["reader", "writer", "stripped"].map {
            try String(contentsOf: root.appending(path: "Dockerfile.\($0)"), encoding: .utf8)
        }
        #expect(dockerfiles[0] == dockerfiles[1])
        #expect(dockerfiles[0] != dockerfiles[2])
        for command in commands {
            let index = try #require(command.firstIndex(of: "--scratch-path"))
            let scratch = command[index + 1]
            let dockerfile = dockerfiles[command.contains("-s") ? 2 : 0]
            #expect(
                dockerfile.contains("./\(scratch)/\(Architecture.current.swiftBuildLinuxDirectory)/release/Worker "))
        }
    }

    @Test func zipPathsMatchBuildInputs() throws {
        let context = makeContext()
        func path(
            _ name: String, target: String = "Worker",
            build: AWS.Function.FunctionBuild = .docker, options: BuildOptions = []
        ) throws -> String {
            let function = AWS.Function(
                name, targetName: target, build: build, buildOptions: options, context: context)
            let values = try properties(of: function.function)
            let code = try #require(values["code"] as? [String: String])
            return try #require(code["fn::fileArchive"])
        }
        let initial = try path("reader")
        #expect(try path("writer") == initial)
        #expect(try path("stripped", options: [.stripSymbols]) != initial)
        #expect(try path("sdk", build: .staticLinuxSDK) != initial)
        #expect(try path("cleanup", target: "Cleanup") != initial)
        // Four compilations and four archive steps for five functions.
        #expect(context.store.builds.count == 8)
    }

    @Test("Packaging refreshes optional assets and Swift resource bundles")
    func zipAssets() throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let release = root.appending(path: "release")
        let archive = root.appending(path: "lambda")
        let assets = ["Content", "Public", "Output", "Resources"]
        for path in ["release/Worker", "release/Worker.resources/locale", "release/Other"] + assets.map({ "\($0)/a" }) {
            try Files.createFile(atPath: root.appending(path: path).path, contents: path)
        }
        func stage() throws -> [String] {
            try Builder.stageLambda(
                targetName: "Worker", projectDirectory: root.path,
                releaseDirectory: release.path, archiveDirectory: archive.path)
        }
        let required = ["--recurse-paths", "--symlinks", "package.zip", "bootstrap", "Worker.resources"]
        #expect(try stage() == required + assets)
        let bootstrap = try String(contentsOf: archive.appending(path: "bootstrap"), encoding: .utf8)
        #expect(bootstrap == "release/Worker")
        for file in ["Worker.resources/locale"] + assets.map({ "\($0)/a" }) {
            #expect(Files.fileExists(atPath: archive.appending(path: file).path))
        }
        #expect(!Files.fileExists(atPath: archive.appending(path: "Other").path))

        try FileManager.default.removeItem(at: root.appending(path: "Output"))
        #expect(try stage() == required + ["Content", "Public", "Resources"])
        #expect(!Files.fileExists(atPath: archive.appending(path: "Output").path))
    }
}
