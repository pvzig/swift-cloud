public struct Provider: Sendable {
    public let plugin: Pulumi.Plugin
    public let settings: [String: ConfigurationValue]
    public let dependencies: [Pulumi.Plugin]

    /// Raw values for components that need to read a configured setting.
    public var configuration: [String: String?] {
        settings.mapValues(\.value)
    }

    public init(
        plugin: Pulumi.Plugin,
        settings: [String: ConfigurationValue],
        dependencies: [Pulumi.Plugin] = []
    ) {
        self.plugin = plugin
        self.settings = settings
        self.dependencies = dependencies
    }

    /// Compatibility with configurations declared before per-value sensitivity.
    @available(*, deprecated, message: "Use settings: and mark each value as .secret or .plaintext.")
    public init(
        plugin: Pulumi.Plugin,
        configuration: [String: String?],
        dependencies: [Pulumi.Plugin] = []
    ) {
        var settings: [String: ConfigurationValue] = [:]
        for (key, value) in configuration {
            let name = "\(plugin.name):\(key)".lowercased()
            let secret = ["secret", "password", "token", "apikey"].contains(where: name.contains)
            settings[key] = secret ? .secret(value) : .plaintext(value)
        }
        self.init(plugin: plugin, settings: settings, dependencies: dependencies)
    }

    public var name: String {
        plugin.name
    }
}
