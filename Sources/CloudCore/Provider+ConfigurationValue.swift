extension Provider {
    /// Controls how Pulumi persists a stack setting. A nil or empty value removes it.
    public enum ConfigurationValue: Sendable {
        case plaintext(String?)
        case secret(String?)

        var value: String? {
            switch self {
            case .plaintext(let value), .secret(let value): value
            }
        }
    }
}
