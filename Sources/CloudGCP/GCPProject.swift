import CloudCore

public protocol GCPProject: Project {
    var projectID: String { get }
    var region: GCP.Region { get }
}

extension GCPProject {
    public var region: GCP.Region {
        .usCentral1
    }

    public var providers: [Provider] {
        [.gcp(projectID: projectID, region: region)]
    }

    public var home: any HomeProvider {
        .gcp(projectID: projectID, location: region)
    }
}

extension Context {
    public var gcpProjectID: String {
        guard let project = project as? any GCPProject else {
            fatalError("Project definition does not conform to GCPProject")
        }
        return project.projectID
    }

    public var gcpRegion: GCP.Region {
        guard let project = project as? any GCPProject else {
            fatalError("Project definition does not conform to GCPProject")
        }
        return project.region
    }

    /// The stage token used to build Google Cloud physical resource names.
    ///
    /// Google Cloud requires resource names to match `[a-z]([-a-z0-9]*[a-z0-9])?`,
    /// and Pub/Sub and Cloud Storage reject names that begin with `goog`. Stages
    /// default to the current git branch, which frequently starts with a ticket
    /// number, so such stages are prefixed instead of failing every resource at
    /// apply time. The prefixed form also carries a digest of the original stage
    /// so it cannot collide with a branch that is literally named `s-<stage>`.
    public var gcpStage: String {
        guard stage.isEmpty == false else {
            return "s"
        }
        guard let first = stage.first, first.isLetter, stage.hasPrefix("goog") == false else {
            return "s-\(stage)-\(digest(stage, length: 4))"
        }
        return stage
    }
}

extension GCP {
    /// A Cloud Storage bucket name built from `parts`.
    ///
    /// Bucket names must not contain `google` anywhere, so that word is shortened
    /// in every component, including stage names such as `google-sso`.
    static func bucketName(_ parts: any Input<String>..., maxLength: Int = 63) -> String {
        let joined = parts.map(\.description).joined(separator: " ")
        return tokenize(joined, maxLength: maxLength)
            .replacingOccurrences(of: "google", with: "ggl")
    }
}
