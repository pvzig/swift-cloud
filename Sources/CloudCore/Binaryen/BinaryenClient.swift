import Foundation

// https://github.com/WebAssembly/binaryen/releases
public let BinaryenVersion = "121"

extension Binaryen {
    public struct Client: Sendable {
        public enum SetupError: Error {
            case downloadFailed
            case extractionFailed
        }

        public let version: String

        public var isSetup: Bool {
            installer.isInstalled
        }

        public init(version: String = BinaryenVersion) {
            precondition(!version.isEmpty && !version.contains("/"), "A CLI version must be a single path component.")
            self.version = version
        }
    }
}

extension Binaryen.Client {
    private var binaryenPath: String {
        "\(Context.cloudBinDirectory)/binaryen-\(version)"
    }

    private var installer: CLIInstaller {
        CLIInstaller(
            directory: URL(filePath: binaryenPath), executable: "bin/wasm-opt",
            downloadFailed: SetupError.downloadFailed, extractionFailed: SetupError.extractionFailed)
    }

    private var executablePath: String {
        installer.directory.appending(path: installer.executable).path
    }
}

extension Binaryen.Client {
    public func setup() async throws {
        guard !isSetup else { return }
        let spinner = UI.spinner(label: "Installing Swift Cloud")
        defer { spinner.stop() }

        let arch = Architecture.current.binaryenArchitecture
        let platform = Platform.current.binaryenPlatform
        let url =
            "https://github.com/WebAssembly/binaryen/releases/download/version_\(version)/binaryen-version_\(version)-\(arch)-\(platform).tar.gz"

        try await installer.install(from: url)
    }
}

extension Binaryen.Client {
    public func optimize(input: String, output: String) async throws {
        if !isSetup {
            try await setup()
        }
        try await shellOut(
            to: .path(.init(executablePath)),
            arguments: ["-Oz", "-ffm", "-o", output, input]
        )
    }
}
