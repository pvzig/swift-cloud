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

            let plan = LinuxBuild(
                targetName: targetName, architecture: .x86,
                toolchain: build == .docker ? .ubuntu : .staticLinuxSDK)
            let dockerfile = plan.ubuntuDockerfile(port: instancePort, arguments: arguments.isEmpty ? nil : arguments)
            // A Dockerfile on disk gets its own ignore file, which BuildKit and
            // docker-build's context hash prefer over the project's root
            // `.dockerignore`. Sending only the build products keeps the binary in
            // the context even when the project ignores `.build`, and keeps
            // unrelated files such as the Pulumi state in `.cloud` from changing
            // the context hash and forcing a rebuild on every deploy.
            let dockerfilePath = context.builder.dockerfilePath("gcp-\(name)")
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
                    "platforms": ["linux/\(plan.architecture.dockerPlatform)"],
                    "tags": [imageTag],
                ],
                options: options,
                context: context,
                dependsOn: [repository]
            )

            // docker-build validates the Dockerfile during preview too, so it is
            // written for every command rather than only before a deployment.
            self.dockerfile = dockerfile
            self.dockerIgnore = plan.dockerIgnore
            self.dockerfilePath = dockerfilePath
            plan.prepareDockerfile(dockerfile, at: dockerfilePath, in: context.store)
            plan.schedule(in: context.store)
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
