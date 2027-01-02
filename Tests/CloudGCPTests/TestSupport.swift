import Foundation
import Testing

@testable import CloudCore
@testable import CloudGCP

struct TestGCPProject: GCPProject {
    let projectID = "example-project"
    let region = GCP.Region.usEast1

    func build() async throws -> Outputs {
        [:]
    }
}

func makeContext(stage: String = "testing") -> Context {
    Context(
        stage: stage,
        project: TestGCPProject(),
        package: .init(name: "test"),
        store: .init(),
        builder: .init()
    )
}

func resource(
    type: String,
    in context: Context,
    chosenName: String? = nil,
    sourceLocation: SourceLocation = #_sourceLocation
) throws -> Resource {
    let matches = context.store.resources.filter {
        $0.type == type && (chosenName == nil || $0.chosenName == chosenName)
    }
    try #require(
        matches.count == 1,
        "Expected one \(type) for \(chosenName ?? "any name"), found \(matches.map(\.chosenName))",
        sourceLocation: sourceLocation
    )
    return matches[0]
}

func properties(
    type: String,
    in context: Context,
    chosenName: String? = nil,
    sourceLocation: SourceLocation = #_sourceLocation
) throws -> [String: Any] {
    let resource = try resource(
        type: type,
        in: context,
        chosenName: chosenName,
        sourceLocation: sourceLocation
    )
    return try properties(of: resource, sourceLocation: sourceLocation)
}

func properties(
    of resource: Resource,
    sourceLocation: SourceLocation = #_sourceLocation
) throws -> [String: Any] {
    let encoded = try JSONEncoder().encode(
        try #require(resource.properties, sourceLocation: sourceLocation)
    )
    return try #require(
        JSONSerialization.jsonObject(with: encoded) as? [String: Any],
        sourceLocation: sourceLocation
    )
}

/// Compare each logical name with the exact definition it owns. Sort object
/// keys while preserving meaningful array order, such as Firestore index fields.
func definitionsByName(_ resources: [Resource]) throws -> [String: String] {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return try resources.reduce(into: [:]) { definitions, resource in
        let data = try encoder.encode(resource.pulumiDefinition)
        definitions[resource.internalName] = String(decoding: data, as: UTF8.self)
    }
}

func checkComputeNameLimits(in context: Context, sourceLocation: SourceLocation = #_sourceLocation) throws {
    // GlobalNetworkEndpoint identifies an endpoint by its group and address.
    let named = context.store.resources.filter {
        $0.type.hasPrefix("gcp:compute:") && $0.type != "gcp:compute:GlobalNetworkEndpoint"
    }
    try #require(!named.isEmpty, sourceLocation: sourceLocation)
    for resource in named {
        let values = try properties(of: resource, sourceLocation: sourceLocation)
        let name = try #require(values["name"] as? String, "\(resource.chosenName)", sourceLocation: sourceLocation)
        #expect((1...63).contains(name.count), "\(resource.chosenName)", sourceLocation: sourceLocation)
    }
}

func variableDefinitions(
    in context: Context,
    sourceLocation: SourceLocation = #_sourceLocation
) throws -> [String: Any] {
    let definitions = try context.store.pulumiVariables()
    let encoded = try JSONEncoder().encode(definitions)
    return try #require(
        JSONSerialization.jsonObject(with: encoded) as? [String: Any],
        sourceLocation: sourceLocation
    )
}
