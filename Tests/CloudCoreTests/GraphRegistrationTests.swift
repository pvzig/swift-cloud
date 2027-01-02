import Testing

@testable import CloudCore

struct GraphRegistrationTests {
    @Test func concurrentGraphConstruction() async {
        let context = makeContext()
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
            let context = makeContext()
            _ = Resource(
                name: "assets", type: "test:Bucket", properties: ["project": "one"], options: nil, context: context)
            _ = Resource(
                name: "assets", type: "test:Bucket", properties: ["project": "two"], options: nil, context: context)
        }
    }

    @Test func contextReleasesItsGraph() throws {
        weak var previous: Context?
        weak var store: Store?
        do {
            let context = makeContext()
            previous = context
            store = context.store
            let provider = Resource(
                name: "provider", type: "pulumi:providers:demo", properties: nil, options: nil, context: context)
            let bucket = Resource.shared(
                name: "bucket", type: "demo:Bucket", properties: nil,
                options: .provider(provider), context: context, dependsOn: [provider])
            context.store.mergeOptions(.dependsOn([provider]).protect(), into: bucket)
            _ = Variable<String>.invoke(name: "name", function: "demo:getName", context: context)
            #expect(bucket.pulumiDefinition.options?.dependsOn?.count == 1)
            #expect(bucket.pulumiDefinition.options?.protect == true)
            #expect(try context.store.pulumiVariables().count == 1)
        }
        #expect(previous == nil)
        #expect(store == nil)
    }

    @Test func escapedResourceRetainsItsContext() throws {
        let bucket = Resource(
            name: "bucket", type: "demo:Bucket", properties: nil, options: nil, context: makeContext())
        let store = bucket.context.store
        let lookup = try #require(store.resource(type: "demo:Bucket", chosenName: "bucket"))
        #expect(lookup.context === bucket.context)
        #expect(store.pulumiResources()[bucket.internalName]?.type == bucket.type)
    }
}
