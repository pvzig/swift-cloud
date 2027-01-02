import Testing

@testable import CloudCore

@Suite("Project Tests")
struct ProjectTests {
    @Test("The stage and fallback package name are normalized for deployment")
    func buildContext() {
        let context = makeContext(stage: "feature/InvoiceHistory", packageName: "Billing Service")
        #expect(context.stage == "feature-invoice-history")
        #expect(context.name == "billing-service")
    }

    @Test("Resource options and explicit dependencies are combined")
    func combinedDependencies() throws {
        let context = makeContext()
        let optionDependency = Resource(
            name: "option-dependency",
            type: "test:Dependency",
            properties: nil,
            options: nil,
            context: context
        )
        let explicitDependency = Resource(
            name: "explicit-dependency",
            type: "test:Dependency",
            properties: nil,
            options: nil,
            context: context
        )
        let resource = Resource(
            name: "subject",
            type: "test:Subject",
            properties: nil,
            options: .dependsOn([optionDependency]),
            context: context,
            dependsOn: [explicitDependency]
        )

        let definition = try #require(resource.pulumiProjectResources().values.first)
        let dependencies = try #require(definition.options?.dependsOn)
        #expect(
            dependencies.map(\.description) == [
                "${testing-option-dependency}",
                "${testing-explicit-dependency}",
            ])
    }
}
