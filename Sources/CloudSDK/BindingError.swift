/// Invalid or missing runtime binding configuration. Values never include credentials.
public enum BindingError: Error, Sendable, Equatable {
    case missingEnvironmentVariable(String)
    case invalidResourceName(String)
}
