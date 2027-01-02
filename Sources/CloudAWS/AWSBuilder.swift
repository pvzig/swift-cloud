import CloudCore

extension Builder {
    public func packageForAwsLambda(
        targetName: String,
        architecture: Architecture = .current,
        swiftBuildDirectory: String? = nil
    ) async throws {
        let swiftBuildDirectory = swiftBuildDirectory ?? architecture.swiftBuildLinuxDirectory
        try await Self.packageLambda(
            targetName: targetName, projectDirectory: Context.projectDirectory,
            releaseDirectory: "\(Context.buildDirectory)/\(swiftBuildDirectory)/release",
            archiveDirectory: "\(Context.buildDirectory)/lambda/\(targetName)")
    }

    static func packageLambda(
        targetName: String, projectDirectory: String, releaseDirectory: String, archiveDirectory: String
    ) async throws {
        let arguments = try stageLambda(
            targetName: targetName, projectDirectory: projectDirectory,
            releaseDirectory: releaseDirectory, archiveDirectory: archiveDirectory)
        try await shellOut(to: .name("zip"), arguments: arguments, workingDirectory: archiveDirectory)
    }

    static func stageLambda(
        targetName: String, projectDirectory: String, releaseDirectory: String, archiveDirectory: String
    ) throws -> [String] {
        if Files.fileExists(atPath: archiveDirectory) {
            try Files.removeDirectory(atPath: archiveDirectory)
        }
        try Files.createDirectory(atPath: archiveDirectory)
        try Files.copyFile(fromPath: "\(releaseDirectory)/\(targetName)", toPath: "\(archiveDirectory)/bootstrap")
        var zipArguments = [
            "--recurse-paths",
            "--symlinks",
            "package.zip",
            "bootstrap",
        ]
        for (fileName, filePath) in try Files.scanDirectory(atPath: releaseDirectory).sorted(by: { $0.name < $1.name })
        {
            guard fileName.hasSuffix(".resources") else {
                continue
            }
            try Files.copyFile(fromPath: filePath, toPath: "\(archiveDirectory)/\(fileName)")
            zipArguments.append(fileName)
        }

        for directory in ["Content", "Public", "Output", "Resources"] {
            let source = "\(projectDirectory)/\(directory)"
            guard Files.fileExists(atPath: source) else { continue }
            try Files.copyDirectory(fromPath: source, toPath: "\(archiveDirectory)/\(directory)")
            zipArguments.append(directory)
        }

        return zipArguments
    }
}
