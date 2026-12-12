import CloudSDK
import PubSub

extension TopicBinding {
    /// Creates a standalone builder. The resulting publisher owns its connection;
    /// await its `shutdown()` after the final flush.
    public func publisher() -> PublisherBuilder {
        Publisher.builder(id)
    }

    /// Borrows a shared base publisher. The application owns its shutdown.
    public func publisher(using base: BasePublisher) -> PublisherPartialBuilder {
        base.publisher(id)
    }
}
