/// A Cloud Storage bucket's plain name, as exported by bucket links.
public struct BucketBinding: Sendable, Equatable, Hashable {
    public let name: String

    public init(name: String) throws {
        try ResourceName.component(name)
        self.name = name
    }
}
