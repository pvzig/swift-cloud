/// Supplies binding metadata to the CloudSDK and a workload's environment.
public protocol LinkMetadataProvider {
    associatedtype NameType: Input<String>
    var name: NameType { get }

    var properties: LinkProperties? { get }
}

extension LinkMetadataProvider {
    public var properties: LinkProperties? {
        nil
    }

    public var environmentVariables: [String: any Input<String>] {
        guard let properties else {
            return [:]
        }

        return properties.properties.reduce(into: [:]) {
            $0[properties.environmentKey($1.key)] = $1.value
        }
    }

    /// Links the current resource to the current context,
    /// ensuring it is written to the CloudSDK resources.
    @discardableResult
    public func linked(context: Context = .current) -> Self {
        context.store.track(self)
        return self
    }
}
