/// The compiler inputs for one Linux product. A store covers one Swift
/// toolchain invocation. Image names, ports and commands do not affect the
/// compiled binary, but they do require separate Dockerfiles.
package struct LinuxBuild: Sendable {
    package enum Toolchain: String, Sendable {
        case ubuntu
        case amazonLinux
        case staticLinuxSDK
    }

    package let key: String
    package let architecture: Architecture
    private let targetName: String
    private let toolchain: Toolchain
    private let options: BuildOptions
    private let scratchDirectory: String?
    private let runsOnAmazonLinux2: Bool

    package init(
        targetName: String, architecture: Architecture, toolchain: Toolchain,
        runtime: String? = nil, runsOnAmazonLinux2: Bool = false, options: BuildOptions = []
    ) {
        self.targetName = targetName
        self.architecture = architecture
        self.toolchain = toolchain
        self.runsOnAmazonLinux2 = runsOnAmazonLinux2
        self.options = options
        key = digest(
            targetName, architecture.dockerPlatform, toolchain.rawValue, runtime ?? "",
            String(runsOnAmazonLinux2), String(options.rawValue), length: 32)

        // Isolate Lambda binaries and their resource bundles until the image
        // or archive reads them. The other images use SwiftPM's triple layout.
        scratchDirectory = runtime == nil ? nil : "swift-cloud/\(key)"
    }

    package var swiftBuildDirectory: String {
        let triple =
            toolchain == .staticLinuxSDK
            ? architecture.swiftBuildStaticLinuxDirectory : architecture.swiftBuildLinuxDirectory
        return scratchDirectory.map { "\($0)/\(triple)" } ?? triple
    }

    package func schedule(in store: Store) {
        store.build(key: "linux-\(key)") { context in
            let scratchPath = scratchDirectory.map { ".build/\($0)" }
            switch toolchain {
            case .ubuntu:
                try await context.builder.buildUbuntu(targetName: targetName, architecture: architecture)
            case .amazonLinux:
                try await context.builder.buildAmazonLinux(
                    targetName: targetName, architecture: architecture, buildOptions: options,
                    runsOnAmazonLinux2: runsOnAmazonLinux2, scratchPath: scratchPath)
            case .staticLinuxSDK:
                try await context.builder.buildStaticLinux(
                    targetName: targetName, architecture: architecture, buildOptions: options, scratchPath: scratchPath)
            }
        }
    }

    package var dockerIgnore: String {
        Docker.Dockerfile.ignoreAllExceptBuildProducts(
            targetName: targetName, swiftBuildDirectory: swiftBuildDirectory)
    }

    package func prepareDockerfile(_ contents: String, at path: String, in store: Store) {
        store.prepare { _ in
            try Docker.Dockerfile.write(contents, to: path, ignore: dockerIgnore)
        }
    }

    package func ubuntuDockerfile(port: Int, arguments: [String]?) -> String {
        Docker.Dockerfile.ubuntu(
            targetName: targetName, architecture: architecture, port: port,
            arguments: arguments ?? ["--hostname", "0.0.0.0", "--port", "\(port)"],
            swiftBuildDirectory: swiftBuildDirectory)
    }
}
