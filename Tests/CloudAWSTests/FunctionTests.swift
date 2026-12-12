import Foundation
import Testing

@testable import CloudAWS
@testable import CloudCore

@Suite("AWS Lambda function permissions")
struct FunctionTests {
    private struct ProjectFixture: AWSProject {
        var home: any HomeProvider { .local() }
        func build() async throws -> Outputs { [:] }
    }

    @Test("The public invoke grant only applies to requests through the function URL")
    func publicURLPermission() throws {
        let context = Context(
            stage: "test", project: ProjectFixture(), package: .init(name: "app"),
            store: .init(), builder: .init()
        )
        try Context.$current.withValue(context) {
            _ = AWS.Function("handler", targetName: "Handler", url: .enabled())
            let permission = try #require(context.store.resources.first { $0.type == "aws:lambda:Permission" })
            let data = try JSONEncoder().encode(permission.properties)
            let properties = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(properties["action"] as? String == "lambda:InvokeFunction")
            #expect(properties["principal"] as? String == "*")
            #expect(properties["invokedViaFunctionUrl"] as? Bool == true)
        }
    }
}
