import CloudSDK
import GoogleCloudTasksV2
import GoogleGax
import GoogleWKT

/// Enqueues native Cloud Tasks requests in one bound queue. The supplied client
/// owns authentication and retry policies; queue-level OIDC routing remains native.
public struct QueueClient: Sendable {
    public let binding: QueueBinding
    private let client: any GoogleCloudTasksV2.Clients.CloudTasksProtocol

    public init(_ binding: QueueBinding, client: any GoogleCloudTasksV2.Clients.CloudTasksProtocol) {
        self.binding = binding
        self.client = client
    }

    /// `taskID` requests Cloud Tasks deduplication; omitting it lets the service
    /// allocate an ID. Scheduled timestamps and bodies pass through unchanged.
    public func enqueueHTTP(
        _ request: HttpRequest,
        taskID: String? = nil,
        scheduleTime: WKTTimestamp? = nil,
        options: RequestOptions = .init()
    ) async throws -> GoogleCloudTasksV2.Task {
        var task = GoogleCloudTasksV2.Task()
        task.messageType = .httpRequest(request)
        task.scheduleTime = scheduleTime
        if let taskID {
            task.name = try binding.taskName(taskID)
        }
        return try await enqueue(task, options: options)
    }

    /// Preserves the full native task model, including dispatch deadlines and
    /// App Engine requests. A supplied task name must belong to this queue.
    public func enqueue(
        _ task: GoogleCloudTasksV2.Task,
        options: RequestOptions = .init()
    ) async throws -> GoogleCloudTasksV2.Task {
        if !task.name.isEmpty {
            let prefix = "\(binding.id)/tasks/"
            guard task.name.hasPrefix(prefix),
                try binding.taskName(String(task.name.dropFirst(prefix.count))) == task.name
            else {
                throw CloudSDK.BindingError.invalidResourceName(task.name)
            }
        }
        return try await client.createTask(
            request: .init().with {
                $0.parent = binding.id
                $0.task = task
            },
            options: options
        )
    }
}
