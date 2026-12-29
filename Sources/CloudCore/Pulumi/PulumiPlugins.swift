extension Pulumi {
    public struct Plugin: Sendable, Hashable {
        public let name: String
        public let version: String
        public let repo: String

        public var server: String {
            "https://github.com/\(repo)/releases/download/v\(version)/"
        }

        public init(name: String, version: String, repo: String) {
            self.name = name
            self.version = version
            self.repo = repo
        }
    }
}

extension Pulumi.Plugin {
    // https://github.com/pulumi/pulumi-aws
    public static let aws = Pulumi.Plugin(
        name: "aws",
        version: "7.20.0",
        repo: "pulumi/pulumi-aws"
    )

    // https://github.com/pulumi/pulumi-awsx
    public static let awsx = Pulumi.Plugin(
        name: "awsx",
        version: "3.1.0",
        repo: "pulumi/pulumi-awsx"
    )

    // https://github.com/pulumi/pulumi-cloudflare
    public static let cloudflare = Pulumi.Plugin(
        name: "cloudflare",
        version: "6.11.0",
        repo: "pulumi/pulumi-cloudflare"
    )

    // https://github.com/pulumi/pulumi-digitalocean
    public static let digitalocean = Pulumi.Plugin(
        name: "digitalocean",
        version: "4.55.0",
        repo: "pulumi/pulumi-digitalocean"
    )

    // https://github.com/pulumi/pulumi-docker-build
    public static let dockerBuild = Pulumi.Plugin(
        name: "docker-build",
        version: "0.0.22",
        repo: "pulumi/pulumi-docker-build"
    )

    // https://github.com/pulumi/pulumi-fastly
    public static let fastly = Pulumi.Plugin(
        name: "fastly",
        version: "11.2.0",
        repo: "pulumi/pulumi-fastly"
    )

    // https://github.com/pulumi/pulumi-gcp
    public static let gcp = Pulumi.Plugin(
        name: "gcp",
        version: "9.33.0",
        repo: "pulumi/pulumi-gcp"
    )

    // 8.39 omits a zero manualInstanceCount. 9.33 sends it even for
    // automatic pools, which the Cloud Run API rejects. Recheck both
    // automatic scaling and manual zero when updating the GCP plugin.
    package static let gcpAutomaticWorker = Pulumi.Plugin(
        name: gcp.name,
        version: "8.39.0",
        repo: gcp.repo
    )

    // https://github.com/pulumi/pulumi-random
    public static let random = Pulumi.Plugin(
        name: "random",
        version: "4.18.4",
        repo: "pulumi/pulumi-random"
    )

    // https://github.com/pulumi/pulumi-str
    public static let str = Pulumi.Plugin(
        name: "str",
        version: "1.0.0",
        repo: "pulumi/pulumi-str"
    )

    // https://github.com/pulumiverse/pulumi-vercel
    public static let vercel = Pulumi.Plugin(
        name: "vercel",
        version: "3.15.1",
        repo: "pulumiverse/pulumi-vercel"
    )
}
