import CloudSDK
import PubSub

extension SubscriptionBinding {
    /// Borrows the subscriber and retains its native streaming, flow-control,
    /// acknowledgement and shutdown behavior. The application owns shutdown.
    public func subscribe(using subscriber: Subscriber) -> Subscribe {
        subscriber.subscribe(id)
    }
}
