import Foundation
import Testing

@testable import CloudAWS
@testable import CloudCore

@Suite("AWS Lambda function permissions")
struct FunctionTests {
    @Test("The public invoke grant only applies to requests through the function URL")
    func publicURLPermission() throws {
        let context = makeContext()
        try Context.$current.withValue(context) {
            _ = AWS.Function("handler", targetName: "Handler", url: .enabled())
            let permission = try #require(context.store.resources.first { $0.type == "aws:lambda:Permission" })
            let properties = try properties(of: permission)
            #expect(properties["action"] as? String == "lambda:InvokeFunction")
            #expect(properties["principal"] as? String == "*")
            #expect(properties["invokedViaFunctionUrl"] as? Bool == true)
        }
    }
}
