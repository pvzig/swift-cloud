import Testing

@testable import CloudCore

struct GraphRegistrationTests {
    @Test func concurrentGraphConstruction() async {
        let context = CoreRegressionTests().makeContext()
        let environment = Environment(shape: .keyValue, context: context)
        let count = 250
        await withTaskGroup(of: Void.self) { tasks in
            for i in 0..<count {
                tasks.addTask {
                    let key = "item-\(i)"
                    let dependency = Resource(
                        name: key, type: "test:Value", properties: nil, options: nil, context: context)
                    _ = Resource.shared(
                        name: "common", type: "test:Shared", properties: nil, options: .dependsOn([dependency]),
                        context: context)
                    context.store.setOutput(key, value: "ok")
                    context.store.build(key: key) { _ in }
                    context.store.build(key: "common") { _ in }
                    _ = Variable<String>(name: key, definition: "value", context: context)
                    environment[key] = key
                }
            }
        }
        #expect(context.store.outputs.count == count)
        #expect(context.store.variables.count == count)
        #expect(context.store.builds.count == count + 1)
        #expect(context.store.resources.count == count + 1)
        #expect(environment.values.count == count)
        let graph = context.store.pulumiResources()
        #expect(graph["testing-common"]?.options?.dependsOn?.count == count)
    }

    @Test func duplicateOrdinaryDeclarationsFailEvenForSameType() async {
        await #expect(processExitsWith: .failure) {
            let context = CoreRegressionTests().makeContext()
            _ = Resource(
                name: "assets", type: "test:Bucket", properties: ["project": "one"], options: nil, context: context)
            _ = Resource(
                name: "assets", type: "test:Bucket", properties: ["project": "two"], options: nil, context: context)
        }
    }
}
