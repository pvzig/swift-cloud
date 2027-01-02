import Foundation
import RegexBuilder

public struct Builder: Sendable {
    public enum BuildError: Error, CustomStringConvertible {
        case invalidSwiftVersion
        /// The toolchain only builds for Amazon Linux 2023, but the target runs
        /// on Amazon Linux 2.
        case amazonLinux2Unsupported(swiftVersion: String)

        public var description: String {
            switch self {
            case .invalidSwiftVersion:
                "Unable to read the Swift version from `swift --version`."
            case .amazonLinux2Unsupported(let swiftVersion):
                """
                Swift \(swiftVersion) only builds for Amazon Linux 2023, so its binaries do not \
                start on Amazon Linux 2. Use an Amazon Linux 2023 runtime (.al2023) or build \
                with the static Linux SDK (.staticLinuxSDK).
                """
            }
        }
    }

    public let binaryen: Binaryen.Client

    typealias Runner = @Sendable (String, [String], [String: String], ShellEventHandler?) async throws -> String
    private let run: Runner

    private let assetsDirectory: String

    package func dockerfilePath(_ name: String) -> String {
        Docker.Dockerfile.filePath(name, directory: assetsDirectory)
    }

    init(
        assetsDirectory: String = Context.cloudAssetsDirectory,
        run: @escaping Runner = { executable, arguments, environment, onEvent in
            try await shellOut(
                to: .name(executable), arguments: arguments, environment: environment, onEvent: onEvent
            ).stdout
        }
    ) {
        binaryen = .init()
        self.assetsDirectory = assetsDirectory
        self.run = run
    }
}

extension BuildOptions {
    fileprivate func flags(scratchPath: String?) -> [String] {
        var flags = scratchPath.map { ["--scratch-path", $0] } ?? []
        if contains(.stripSymbols) { flags += ["-Xlinker", "-s"] }
        return flags
    }
}

extension Builder {
    public func currentSwiftVersion() async throws -> String {
        let output = try await run("swift", ["--version"], Files.currentEnvironment(), nil)
        let regex = Regex {
            "Swift version "
            Capture {
                OneOrMore(.digit)
                "."
                OneOrMore(.digit)
            }
        }
        guard let match = output.firstMatch(of: regex) else {
            throw BuildError.invalidSwiftVersion
        }
        return .init(match.1)
    }
}

extension Builder {
    /// - Parameter runsOnAmazonLinux2: Whether the binary is deployed to an
    ///   Amazon Linux 2 runtime, which a toolchain that only builds for Amazon
    ///   Linux 2023 cannot target.
    public func buildAmazonLinux(
        targetName: String,
        architecture: Architecture = .current,
        buildOptions: BuildOptions = [],
        runsOnAmazonLinux2: Bool = false
    ) async throws {
        try await buildAmazonLinux(
            targetName: targetName, architecture: architecture, buildOptions: buildOptions,
            runsOnAmazonLinux2: runsOnAmazonLinux2, scratchPath: nil)
    }

    func buildAmazonLinux(
        targetName: String, architecture: Architecture, buildOptions: BuildOptions,
        runsOnAmazonLinux2: Bool, scratchPath: String?
    ) async throws {
        let flags = ["--static-swift-stdlib"] + buildOptions.flags(scratchPath: scratchPath)

        if isAmazonLinux() && architecture == .current {
            try await buildNative(
                targetName: targetName,
                flags: flags
            )
        } else {
            let swiftVersion = try await currentSwiftVersion()
            let imageName = try Self.amazonLinuxImageName(
                swiftVersion: swiftVersion,
                runsOnAmazonLinux2: runsOnAmazonLinux2
            )
            try await buildDocker(
                targetName: targetName,
                architecture: architecture,
                imageName: imageName,
                flags: flags
            )
        }
    }

    /// The `swift` image that builds a binary for Amazon Linux.
    ///
    /// Swift 6.4 ships no Amazon Linux 2 image; Amazon Linux 2 reached end of
    /// life in July 2026. A binary built on Amazon Linux 2023 links a newer
    /// glibc than Amazon Linux 2 provides and fails to start there, so that
    /// combination is rejected instead of deployed.
    static func amazonLinuxImageName(swiftVersion: String, runsOnAmazonLinux2: Bool) throws -> String {
        switch swiftVersion {
        case "5.10", "6.0", "6.1", "6.2", "6.3":
            return "swift:\(swiftVersion)-amazonlinux2"
        case "6.4":
            guard runsOnAmazonLinux2 == false else {
                throw BuildError.amazonLinux2Unsupported(swiftVersion: swiftVersion)
            }
            return "swift:6.4-amazonlinux2023"
        default:
            fatalError("Unsupported Swift version: \(swiftVersion)")
        }
    }
}

extension Builder {
    public func buildStaticLinux(
        targetName: String, architecture: Architecture = .current, buildOptions: BuildOptions = []
    ) async throws {
        try await buildStaticLinux(
            targetName: targetName, architecture: architecture, buildOptions: buildOptions, scratchPath: nil)
    }

    func buildStaticLinux(
        targetName: String, architecture: Architecture, buildOptions: BuildOptions, scratchPath: String?
    ) async throws {
        let flags =
            ["--swift-sdk", architecture.swiftBuildStaticLinuxDirectory] + buildOptions.flags(scratchPath: scratchPath)

        try await buildNative(
            targetName: targetName,
            flags: flags
        )
    }
}

extension Builder {
    public func buildUbuntu(targetName: String, architecture: Architecture = .current) async throws {
        let swiftVersion = try await currentSwiftVersion()
        let imageName: String
        switch swiftVersion {
        case "5.10", "6.0", "6.1", "6.2", "6.3", "6.4":
            imageName = "swift:\(swiftVersion)-noble"
        default:
            fatalError("Unsupported Swift version: \(swiftVersion)")
        }
        try await buildDocker(
            targetName: targetName,
            architecture: architecture,
            imageName: imageName,
            flags: ["--static-swift-stdlib"],
            pre: "apt-get -q update && apt-get install -y libjemalloc-dev"
        )
    }
}

extension Builder {
    public func buildWasm(targetName: String, architecture: Architecture = .current) async throws {
        let swiftVersion = try await currentSwiftVersion()
        let imageName: String
        let flags: [String]
        let pre: String
        var post = ":"
        switch swiftVersion {
        case "5.10":
            imageName = "ghcr.io/swiftwasm/swift:5.10-focal"
            flags = ["--triple", "wasm32-unknown-wasi"]
            pre = ":"
        case "6.0":
            imageName = "swift:6.0.3"
            flags = ["--swift-sdk", "wasm32-unknown-wasi"]
            pre =
                "swift sdk install https://github.com/swiftwasm/swift/releases/download/swift-wasm-6.0.3-RELEASE/swift-wasm-6.0.3-RELEASE-wasm32-unknown-wasi.artifactbundle.zip --checksum 31d3585b06dd92de390bacc18527801480163188cd7473f492956b5e213a8618"
        case "6.1":
            imageName = "swift:6.1.0"
            flags = ["--swift-sdk", "wasm32-unknown-wasi"]
            pre =
                "swift sdk install https://github.com/swiftwasm/swift/releases/download/swift-wasm-6.1-RELEASE/swift-wasm-6.1-RELEASE-wasm32-unknown-wasi.artifactbundle.zip --checksum 7550b4c77a55f4b637c376f5d192f297fe185607003a6212ad608276928db992"
        case "6.2":
            imageName = "swift:6.2.0"
            flags = ["--swift-sdk", "wasm32-unknown-wasi"]
            pre =
                "swift sdk install https://github.com/swiftwasm/swift/releases/download/swift-wasm-6.2-RELEASE/swift-wasm-6.2-RELEASE-wasm32-unknown-wasip1.artifactbundle.zip --checksum f206a9ff2352f726d88a59d2241b9581264326471265229b7ffd133d2593b92b"
        case "6.4":
            // The official Swift SDK for Wasm must match the toolchain exactly, and
            // is selected by its ID rather than its wasm32-unknown-wasip1 triple.
            imageName = "swift:6.4.0"
            flags = ["--swift-sdk", "swift-6.4.0-RELEASE_wasm"]
            pre =
                "swift sdk install https://download.swift.org/swift-6.4.0-release/wasm-sdk/swift-6.4.0-RELEASE/swift-6.4.0-RELEASE_wasm.artifactbundle.tar.gz --checksum f07b7be3c586d92d7a07051fc6d303b87ebea67eadc40640ba59d5a8b79aa86d"
            // Products land in the SDK's wasip1 directory; copy them to the
            // directory the rest of Swift Cloud reads.
            post = wasmCopyCommand(
                targetName: targetName,
                from: "wasm32-unknown-wasip1",
                to: architecture.swiftBuildWasmDirectory
            )
        default:
            fatalError("Unsupported Swift version: \(swiftVersion)")
        }
        try await buildDocker(
            targetName: targetName,
            imageName: imageName,
            flags: flags,
            pre: pre,
            post: post
        )
        let binaryPath = "\(Context.buildDirectory)/\(architecture.swiftBuildWasmDirectory)/release/\(targetName).wasm"
        try await binaryen.optimize(input: binaryPath, output: binaryPath)
    }
}

extension Builder {
    /// Swift 6.4 defaults to the Swift Build backend, which writes products to
    /// `.build/out/Products/<configuration>-<platform>` instead of
    /// `.build/<triple>/<configuration>`. Every Dockerfile and package step reads
    /// the triple layout, so builds select the native build system, which every
    /// supported toolchain provides.
    static let buildSystemFlags = ["--build-system", "native"]

    private func wasmCopyCommand(targetName: String, from source: String, to destination: String) -> String {
        "mkdir -p .build/\(destination)/release && cp .build/\(source)/release/\(targetName).wasm .build/\(destination)/release/"
    }

    private func buildNative(targetName: String, flags: [String]) async throws {
        let spinner = UI.spinner(label: #"Building target "\#(targetName)""#)
        defer { spinner.stop() }

        var environment = Files.currentEnvironment()
        if Files.fileExists(atPath: SDKResources.sourcePath) {
            environment[SDKResources.environmentKey] = SDKResources.sourcePath
        }
        _ = try await run(
            "swift", Self.buildArguments(targetName: targetName, flags: flags), environment,
            { spinner.push($0.string()) })
    }

    private static func buildArguments(targetName: String, flags: [String]) -> [String] {
        ["build", "-c", "release", "--product", targetName] + buildSystemFlags + flags
    }

    private func buildDocker(
        targetName: String,
        architecture: Architecture = .current,
        imageName: String,
        flags: [String],
        pre: String = ":",
        post: String = ":"
    ) async throws {
        let spinner = UI.spinner(label: #"Building target "\#(targetName)""#)
        defer { spinner.stop() }

        let arguments = Self.buildArguments(targetName: targetName, flags: flags)
        spinner.push("swift " + arguments.joined(separator: " "))

        let sdkEnvironment =
            Files.fileExists(atPath: SDKResources.sourcePath)
            ? [
                "--env",
                "\(SDKResources.environmentKey)=/workspace/\(SDKResources.relativeDirectory)/\(SDKResources.filename)",
            ] : []
        // Pass the product name and flags as separate arguments to bash.
        _ = try await run(
            "docker",
            [
                "run",
                "--platform", "linux/\(architecture.dockerPlatform)",
                "--rm",
                "-v", "\(Files.currentDirectoryPath()):/workspace",
                "-w", "/workspace",
            ] + sdkEnvironment + [
                imageName,
                "bash", "-cl",
                "\(pre) && swift \"$@\" && \(post)", "swift",
            ] + arguments,
            Files.currentEnvironment(), { spinner.push($0.string()) }
        )
    }
}

extension Builder {
    private func isAmazonLinux() -> Bool {
        do {
            let data = try Files.readFile(atPath: "/etc/system-release")
            let text = String(data: data, encoding: .utf8)
            return text?.hasPrefix("Amazon Linux") ?? false
        } catch {
            return false
        }
    }
}
