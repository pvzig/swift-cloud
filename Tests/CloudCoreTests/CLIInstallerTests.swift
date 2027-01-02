import Foundation
import Testing

@testable import CloudCore

struct CLIInstallerTests {
    private enum Failure: Error { case download, extract }

    private func installer(_ root: URL, executable: String) -> CLIInstaller {
        CLIInstaller(
            directory: root.appending(path: "bin/tool"), executable: executable,
            downloadFailed: Failure.download, extractionFailed: Failure.extract)
    }

    private func archive(_ root: URL, containing path: String, to destination: URL) async throws {
        let file = root.appending(path: "release/\(path)")
        try Files.createFile(atPath: file.path, contents: "#!/bin/sh\necho installed\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        try await shellOut(
            to: .path("/usr/bin/tar"), arguments: ["-czf", destination.path, "-C", root.path, "release"])
    }

    @Test("Install each archive layout once", arguments: ["pulumi", "bin/wasm-opt"])
    func install(executable: String) async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let client = installer(root, executable: executable)
        try await client.install { try await archive(root, containing: executable, to: $0) }
        #expect(client.isInstalled)
        let program = client.directory.appending(path: executable)
        #expect(try String(contentsOf: program, encoding: .utf8).contains("echo installed"))
        try await client.install { _ in Issue.record("A working CLI should not be downloaded again") }
        #expect(try Files.scanDirectory(atPath: root.appending(path: "bin").path).map(\.name) == ["tool"])
    }

    @Test("Clean up failed installations and recover an incomplete destination")
    func failedInstall() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let client = installer(root, executable: "pulumi")
        await #expect(throws: Failure.download) {
            try await client.install { url in
                try Data("interrupted".utf8).write(to: url)
                throw Failure.download
            }
        }
        await #expect(throws: Failure.extract) {
            try await client.install { try Data("invalid archive".utf8).write(to: $0) }
        }
        await #expect(throws: Failure.extract) {
            try await client.install { try await archive(root, containing: "other", to: $0) }
        }
        #expect(!client.isInstalled)
        #expect(try Files.scanDirectory(atPath: root.appending(path: "bin").path).isEmpty)

        // A directory can have executable permissions without being a CLI.
        try Files.createDirectory(atPath: client.directory.appending(path: client.executable).path)
        #expect(!client.isInstalled)
        try await client.install { try await archive(root, containing: "pulumi", to: $0) }
        #expect(client.isInstalled)
    }
}
