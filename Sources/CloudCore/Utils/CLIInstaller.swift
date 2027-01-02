import AsyncHTTPClient
import Foundation

/// Install a versioned CLI from a tarball with a single top-level directory.
/// Verify the staged executable before making it available to other commands.
struct CLIInstaller {
    let directory: URL
    let executable: String
    let downloadFailed: any Error
    let extractionFailed: any Error

    var isInstalled: Bool { hasExecutable(in: directory) }

    private func hasExecutable(in directory: URL) -> Bool {
        let path = directory.appending(path: executable).path
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
            && !isDirectory.boolValue && FileManager.default.isExecutableFile(atPath: path)
    }

    func install(from url: String) async throws {
        try await install { archive in
            let response = try await HTTPClient.shared.execute(HTTPClientRequest(url: url), timeout: .seconds(120))
            guard response.status == .ok,
                let length = response.headers["content-length"].first.flatMap(Int.init), length > 0
            else { throw downloadFailed }

            try Data().write(to: archive)
            let output = try FileHandle(forWritingTo: archive)
            defer { try? output.close() }
            var remaining = length
            for try await chunk in response.body {
                guard chunk.readableBytes <= remaining else { throw downloadFailed }
                try output.write(contentsOf: chunk.readableBytesView)
                remaining -= chunk.readableBytes
            }
            guard remaining == 0 else { throw downloadFailed }
        }
    }

    func install(download: (URL) async throws -> Void) async throws {
        guard !isInstalled else { return }
        let files = FileManager.default
        let temporary = directory.deletingLastPathComponent().appending(path: ".install-\(UUID())")
        let archive = temporary.appending(path: "download.tar.gz")
        let staged = temporary.appending(path: "extracted")
        try files.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: temporary) }
        try await download(archive)
        try files.createDirectory(at: staged, withIntermediateDirectories: false)
        do {
            try await shellOut(
                to: .path("/usr/bin/tar"),
                arguments: ["-xzf", archive.path, "-C", staged.path, "--strip-components=1"])
        } catch is ShellError {
            throw extractionFailed
        }
        guard hasExecutable(in: staged) else { throw extractionFailed }

        // A previous interrupted install may have left a nonempty directory.
        // Move it aside on the same volume, then publish the verified tree.
        let previous = temporary.appending(path: "previous")
        if files.fileExists(atPath: directory.path) {
            guard !isInstalled else { return }
            try files.moveItem(at: directory, to: previous)
        }
        do {
            try files.moveItem(at: staged, to: directory)
        } catch {
            if isInstalled { return }
            if files.fileExists(atPath: previous.path) { try files.moveItem(at: previous, to: directory) }
            throw error
        }
    }
}
