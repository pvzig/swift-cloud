import Foundation

public enum Docker {}

extension Docker {
    public enum Dockerfile {}
}

extension Docker.Dockerfile {
    /// Writes a Dockerfile and its Dockerfile-specific ignore file.
    ///
    /// BuildKit prefers `<Dockerfile>.dockerignore` over the build context's
    /// root `.dockerignore`, which commonly excludes `.build`. The default empty
    /// ignore file therefore keeps the prebuilt binary in the context.
    public static func write(_ contents: String, to path: String, ignore: String = "\n") throws {
        try Files.createFile(atPath: path, contents: contents)
        try Files.createFile(atPath: "\(path).dockerignore", contents: ignore)
    }

    /// An ignore file that sends only what a Swift Cloud Dockerfile copies:
    /// the target binary, its resource bundles, and the optional asset folders.
    ///
    /// Keeping the context this small means unrelated changes, such as the
    /// Pulumi state under `.cloud`, do not change the build context.
    public static func ignoreAllExceptBuildProducts(
        targetName: String,
        swiftBuildDirectory: String
    ) -> String {
        let release = ".build/\(swiftBuildDirectory)/release"
        return [
            "*",
            "!\(release)/\(targetName)",
            "!\(release)/*.resources",
            "!Content",
            "!Public",
            "!Resources",
            "!Output",
        ].joined(separator: "\n") + "\n"
    }

    public static func filePath(_ name: String) -> String {
        filePath(name, directory: Context.cloudAssetsDirectory)
    }

    static func filePath(_ name: String, directory: String) -> String {
        "\(directory)/Dockerfile.\(tokenize(name))"
    }
}

extension Docker.Dockerfile {
    private static func formatCommandArguments(_ arguments: [String]) -> String {
        // Docker's exec form is JSON. Invalid quoting can silently select
        // the shell form and change how the runtime receives the arguments.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return arguments.map { argument in
            guard let data = try? encoder.encode(argument) else {
                preconditionFailure("Unable to encode Docker command argument")
            }
            return String(decoding: data, as: UTF8.self)
        }.joined(separator: ", ")
    }

    public static func awsLambda(
        targetName: String,
        architecture: Architecture = .current,
        runtimeBaseImage: String = "public.ecr.aws/lambda/provided:al2023",
        swiftBuildDirectory: String? = nil
    ) -> String {
        let swiftBuildDirectory = swiftBuildDirectory ?? architecture.swiftBuildLinuxDirectory

        return """
            FROM \(runtimeBaseImage)

            COPY ./.build/\(swiftBuildDirectory)/release/\(targetName) /var/runtime/bootstrap
            COPY ./.build/\(swiftBuildDirectory)/release/*.resources /var/runtime/

            # Copy directories if they exist
            COPY ./Content* /var/task/Content
            COPY ./Public* /var/task/Public
            COPY ./Resources* /var/task/Resources
            COPY ./Output* /var/task/Output

            CMD [ "\(targetName)" ]
            """
    }

    public static func amazonLinux(
        targetName: String,
        architecture: Architecture = .current,
        port: Int
    ) -> String {
        amazonLinux(
            targetName: targetName,
            architecture: architecture,
            port: port,
            arguments: ["--hostname", "0.0.0.0", "--port", "\(port)"]
        )
    }

    public static func amazonLinux(
        targetName: String,
        architecture: Architecture = .current,
        port: Int,
        arguments: [String]
    ) -> String {
        let commandArguments = formatCommandArguments(arguments)

        return """
            FROM amazonlinux:2

            WORKDIR /app/

            COPY ./.build/\(architecture.swiftBuildLinuxDirectory)/release/\(targetName) .
            COPY ./.build/\(architecture.swiftBuildLinuxDirectory)/release/*.resources .

            # Copy directories if they exist
            COPY ./Content* /app/Content
            COPY ./Public* /app/Public
            COPY ./Resources* /app/Resources
            COPY ./Output* /app/Output

            ENV SWIFT_BACKTRACE=enable=yes,sanitize=yes,threads=all,images=all,interactive=no,swift-backtrace=./swift-backtrace-static

            EXPOSE \(port)

            ENTRYPOINT [ "./\(targetName)" ]
            CMD [\(commandArguments)]
            """
    }

    public static func ubuntu(
        targetName: String,
        architecture: Architecture = .current,
        port: Int
    ) -> String {
        ubuntu(
            targetName: targetName,
            architecture: architecture,
            port: port,
            arguments: ["--hostname", "0.0.0.0", "--port", "\(port)"]
        )
    }

    public static func ubuntu(
        targetName: String,
        architecture: Architecture = .current,
        port: Int,
        arguments: [String],
        swiftBuildDirectory: String? = nil
    ) -> String {
        let commandArguments = formatCommandArguments(arguments)
        let swiftBuildDirectory = swiftBuildDirectory ?? architecture.swiftBuildLinuxDirectory

        return """
            FROM ubuntu:noble

            RUN export DEBIAN_FRONTEND=noninteractive DEBCONF_NONINTERACTIVE_SEEN=true \
                && apt-get -q update \
                && apt-get -q dist-upgrade -y \
                && apt-get -q install -y \
                libjemalloc2 \
                ca-certificates \
                tzdata \
                libcurl4

            WORKDIR /app/

            COPY ./.build/\(swiftBuildDirectory)/release/\(targetName) .
            COPY ./.build/\(swiftBuildDirectory)/release/*.resources .

            # Copy directories if they exist
            COPY ./Content* /app/Content
            COPY ./Public* /app/Public
            COPY ./Resources* /app/Resources
            COPY ./Output* /app/Output

            ENV SWIFT_BACKTRACE=enable=yes,sanitize=yes,threads=all,images=all,interactive=no,swift-backtrace=./swift-backtrace-static

            EXPOSE \(port)

            ENTRYPOINT [ "./\(targetName)" ]
            CMD [\(commandArguments)]
            """
    }
}
