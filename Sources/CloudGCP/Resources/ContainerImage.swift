import CloudCore

extension GCP {
    /// Builds a Swift executable into an amd64 image and pushes it to Artifact Registry.
    ///
    /// Artifact Registry authentication is intentionally delegated to Docker's
    /// credential store. Run `gcloud auth configure-docker` for the repository's
    /// regional hostname before deploying.
    public struct ContainerImage: GCPResourceProvider {
        public let resource: Resource

        /// The generated Dockerfile and its Dockerfile-specific ignore file.
        let dockerfile: String
        let dockerIgnore: String
        let dockerfilePath: String

        public var digest: Output<String> {
            resource.output.keyPath("digest")
        }

        /// An immutable registry reference containing the pushed image digest.
        public var reference: Output<String> {
            resource.output.keyPath("ref")
        }

        public init(
            _ name: String,
            targetName: String,
            repository: ArtifactRegistry,
            instancePort: Int = 8080,
            arguments: [String] = [],
            build: Build = .docker,
            options: Resource.Options? = nil,
            context: Context = .current
        ) {
            precondition((1...65_535).contains(instancePort), "instancePort must be a valid TCP port")

            let architecture = Architecture.x86
            let swiftBuildDirectory =
                switch build {
                case .docker: architecture.swiftBuildLinuxDirectory
                case .staticLinuxSDK: architecture.swiftBuildStaticLinuxDirectory
                }
            let dockerfile = Docker.Dockerfile.ubuntu(
                targetName: targetName,
                architecture: architecture,
                port: instancePort,
                arguments: arguments.isEmpty
                    ? ["--hostname", "0.0.0.0", "--port", "\(instancePort)"]
                    : arguments,
                swiftBuildDirectory: swiftBuildDirectory
            )
            // A Dockerfile on disk gets its own ignore file, which BuildKit and
            // docker-build's context hash prefer over the project's root
            // `.dockerignore`. Sending only the build products keeps the binary in
            // the context even when the project ignores `.build`, and keeps
            // unrelated files such as the Pulumi state in `.cloud` from changing
            // the context hash and forcing a rebuild on every deploy.
            let dockerfilePath = Docker.Dockerfile.filePath("gcp-\(name)")
            let dockerIgnore = Docker.Dockerfile.ignoreAllExceptBuildProducts(
                targetName: targetName,
                swiftBuildDirectory: swiftBuildDirectory
            )
            let imageName = tokenize(context.gcpStage, name, maxLength: 63)
            let imageTag = "\(repository.registryURI)/\(imageName):\(context.gcpStage)"

            resource = Resource(
                name: "\(name)-image",
                type: "docker-build:Image",
                properties: [
                    // The Swift release binary is built only for deployments. Keep
                    // previews input-complete without asking BuildKit to compile an
                    // image from a binary that preview intentionally did not build.
                    "buildOnPreview": false,
                    "push": true,
                    "dockerfile": ["location": dockerfilePath],
                    "context": ["location": Context.projectDirectory],
                    "platforms": ["linux/amd64"],
                    "tags": [imageTag],
                ],
                options: options,
                context: context,
                dependsOn: [repository]
            )

            // docker-build validates the Dockerfile during preview too, so it is
            // written for every command rather than only before a deployment.
            self.dockerfile = dockerfile
            self.dockerIgnore = dockerIgnore
            self.dockerfilePath = dockerfilePath
            context.store.prepare { _ in
                try Docker.Dockerfile.write(dockerfile, to: dockerfilePath, ignore: dockerIgnore)
            }
            // Several images of one target share one compiled binary.
            context.store.build(key: "gcp-\(build)-\(targetName)") { context in
                switch build {
                case .docker:
                    try await context.builder.buildUbuntu(
                        targetName: targetName,
                        architecture: architecture
                    )
                case .staticLinuxSDK:
                    try await context.builder.buildStaticLinux(
                        targetName: targetName,
                        architecture: architecture
                    )
                }
            }
        }
    }
}

extension GCP.ContainerImage {
    /// How the Swift executable is compiled for the amd64 Cloud Run image.
    public enum Build: Sendable {
        /// Compiles inside a `swift` Ubuntu container. Works without extra setup,
        /// but runs under emulation on Apple silicon.
        case docker
        /// Cross-compiles natively with the static Linux Swift SDK, which must be
        /// installed (`swift sdk install`). Much faster on Apple silicon.
        case staticLinuxSDK
    }
}
