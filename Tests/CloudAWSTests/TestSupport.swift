import Foundation
import Testing

@testable import CloudAWS
@testable import CloudCore

private struct ProjectFixture: AWSProject {
    var home: any HomeProvider { .local() }
    func build() async throws -> Outputs { [:] }
}

func makeContext(stage: String = "test", builder: Builder = .init()) -> Context {
    Context(stage: stage, project: ProjectFixture(), package: .init(name: "app"), store: .init(), builder: builder)
}

func properties(of resource: Resource, sourceLocation: SourceLocation = #_sourceLocation) throws -> [String: Any] {
    let data = try JSONEncoder().encode(resource.properties)
    return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any], sourceLocation: sourceLocation)
}
