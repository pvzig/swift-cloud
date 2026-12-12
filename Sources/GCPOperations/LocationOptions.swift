import ArgumentParser
import GoogleGax

struct LocationOptions: ParsableArguments {
    @Option(help: "Google Cloud project ID or number.") var project: String
    @Option(help: "Cloud Run region, such as us-central1.") var region: String
    @Option(help: "Optional quota/billing project.") var quotaProject: String?

    var parent: String { "projects/\(project)/locations/\(region)" }

    var clientOptions: ClientOptions {
        .init().with { $0.quotaProject = quotaProject }
    }

    func validate() throws {
        try Self.validateComponent(project, label: "project")
        try Self.validateComponent(region, label: "region")
        if let quotaProject { try Self.validateComponent(quotaProject, label: "quota-project") }
    }

    static func validateComponent(_ value: String, label: String) throws {
        guard !value.isEmpty, value != ".", value != "..", value != "-",
            value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") })
        else {
            throw ValidationError("\(label) must be a resource identifier, without a path or wildcard.")
        }
    }
}
