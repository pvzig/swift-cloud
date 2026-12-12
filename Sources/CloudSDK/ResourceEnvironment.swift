/// An explicit environment snapshot validated when the application starts.
/// Pass `ProcessInfo.processInfo.environment` at the application boundary.
public struct ResourceEnvironment: Sendable {
    private let values: [String: String]

    public init(_ values: [String: String]) {
        self.values = values
    }

    public func require(_ name: String) throws -> String {
        guard let value = values[name], !value.isEmpty else {
            throw BindingError.missingEnvironmentVariable(name)
        }
        return value
    }
}
