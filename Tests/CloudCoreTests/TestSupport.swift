@testable import CloudCore

private struct TestProject: Project {
    func build() async throws -> Outputs { [:] }
}

func makeContext(stage: String = "testing", packageName: String = "test") -> Context {
    Context(
        stage: stage,
        project: TestProject(),
        package: .init(name: packageName),
        store: .init(),
        builder: .init()
    )
}
