import CloudCore

extension GCP {
    /// A Cloud Tasks queue for asynchronous, push-oriented work.
    public struct TaskQueue: GCPComponent {
        public let queue: Resource
        public let target: Target?

        /// The physical queue name, `projects/<project>/locations/<region>/queues/<name>`
        /// without the prefix.
        ///
        /// It refers only to the random name suffix, not the queue, so linked
        /// workloads that the queue delivers to do not depend on the queue.
        public let queueName: Output<String>

        /// The queue's region.
        public let location: Region

        /// The fully qualified queue ID, built without referring to the queue.
        public let queueID: Output<String>

        public var name: Output<String> {
            queue.name
        }

        public var id: Output<String> {
            queue.id
        }

        public init(
            _ name: String,
            location: Region? = nil,
            state: State = .running,
            rateLimits: RateLimits = .init(),
            retry: Retry = .init(),
            target: Target? = nil,
            loggingSampleRatio: Double = 0,
            options: Resource.Options? = nil,
            context: Context = .current
        ) {
            precondition(
                (0...1).contains(loggingSampleRatio),
                "loggingSampleRatio must be between 0 and 1"
            )
            rateLimits.validate()
            retry.validate()
            self.target = target
            let projectID = GCP.projectID(options: options, context: context)
            if let target {
                precondition(
                    target.dispatcher.projectID == projectID,
                    "Cloud Tasks requires the OIDC service account to belong to the queue's project"
                )
            }
            let region = GCP.resolvedRegion(location, options: options, context: context)
            self.location = region
            // Cloud Tasks reserves a deleted queue's name for about three days, so
            // removing and redeploying a stage needs a fresh name. The suffix is
            // also regenerated on a region change, which replaces the queue.
            queueName = GCP.uniqueName(
                tokenize(context.gcpStage, name, maxLength: 93),
                resourceName: "\(name)-queue",
                keepers: ["location": region.rawValue],
                context: context
            )
            queueID = "projects/\(projectID)/locations/\(region.rawValue)/queues/\(queueName)"

            queue = Resource(
                name: name,
                type: "gcp:cloudtasks:Queue",
                properties: [
                    "project": projectID,
                    "location": region.rawValue,
                    "name": queueName,
                    "desiredState": state.rawValue,
                    "rateLimits": rateLimits.properties,
                    "retryConfig": retry.properties,
                    "httpTarget": target?.properties,
                    "stackdriverLoggingConfig": [
                        "samplingRatio": loggingSampleRatio
                    ],
                ],
                options: options,
                context: context,
                dependsOn: target?.invocationGrant.map { [$0] }
            )
        }
    }
}

extension GCP.TaskQueue {
    public enum State: String, Sendable {
        case paused = "PAUSED"
        case running = "RUNNING"
    }

    public struct RateLimits: Sendable {
        public let maximumConcurrentDispatches: Int?
        public let maximumDispatchesPerSecond: Double?

        public init(
            maximumConcurrentDispatches: Int? = nil,
            maximumDispatchesPerSecond: Double? = nil
        ) {
            self.maximumConcurrentDispatches = maximumConcurrentDispatches
            self.maximumDispatchesPerSecond = maximumDispatchesPerSecond
        }

        fileprivate var properties: AnyEncodable {
            [
                "maxConcurrentDispatches": maximumConcurrentDispatches,
                "maxDispatchesPerSecond": maximumDispatchesPerSecond,
            ]
        }

        fileprivate func validate() {
            if let maximumConcurrentDispatches {
                precondition(
                    maximumConcurrentDispatches > 0,
                    "maximumConcurrentDispatches must be greater than zero"
                )
            }
            if let maximumDispatchesPerSecond {
                precondition(
                    maximumDispatchesPerSecond > 0,
                    "maximumDispatchesPerSecond must be greater than zero"
                )
            }
        }
    }

    public struct Retry: Sendable {
        public let maximumAttempts: Int
        public let maximumRetryDuration: Duration
        public let minimumBackoff: Duration
        public let maximumBackoff: Duration
        public let maximumDoublings: Int

        public init(
            maximumAttempts: Int = 5,
            maximumRetryDuration: Duration = .seconds(3_600),
            minimumBackoff: Duration = .seconds(1),
            maximumBackoff: Duration = .seconds(3_600),
            maximumDoublings: Int = 5
        ) {
            self.maximumAttempts = maximumAttempts
            self.maximumRetryDuration = maximumRetryDuration
            self.minimumBackoff = minimumBackoff
            self.maximumBackoff = maximumBackoff
            self.maximumDoublings = maximumDoublings
        }

        fileprivate var properties: AnyEncodable {
            [
                "maxAttempts": maximumAttempts,
                "maxRetryDuration": maximumRetryDuration.protobufString,
                "minBackoff": minimumBackoff.protobufString,
                "maxBackoff": maximumBackoff.protobufString,
                "maxDoublings": maximumDoublings,
            ]
        }

        fileprivate func validate() {
            precondition(
                maximumAttempts == -1 || maximumAttempts > 0, "maximumAttempts must be -1 or greater than zero")
            precondition(maximumRetryDuration >= .zero, "maximumRetryDuration must not be negative")
            precondition(minimumBackoff >= .zero, "minimumBackoff must not be negative")
            precondition(maximumBackoff >= minimumBackoff, "maximumBackoff must not precede minimumBackoff")
            precondition(maximumDoublings >= 0, "maximumDoublings must not be negative")
        }
    }

    public enum Target: Sendable {
        /// Routes every task to this service over HTTPS, preserving its path and query.
        case cloudRun(GCP.CloudRunService, serviceAccount: GCP.ServiceAccount)
        /// Sets only the authentication token. The task controls the destination.
        case oidc(serviceAccount: GCP.ServiceAccount, audience: any Input<String>)

        fileprivate var dispatcher: GCP.ServiceAccount {
            switch self {
            case .cloudRun(_, let account), .oidc(let account, _): account
            }
        }

        fileprivate var properties: AnyEncodable {
            switch self {
            case .cloudRun(let service, let serviceAccount):
                [
                    // An OIDC audience alone does not constrain where Cloud Tasks
                    // sends the token. Pin the origin and let tasks choose a path.
                    "uriOverride": [
                        "scheme": "HTTPS",
                        "host": ["fn::select": [2, ["fn::split": ["/", service.url]]]],
                        "port": "443",
                        "uriOverrideEnforceMode": "ALWAYS",
                    ],
                    "oidcToken": [
                        "serviceAccountEmail": serviceAccount.email,
                        "audience": service.url,
                    ],
                ]
            case .oidc(let serviceAccount, let audience):
                [
                    "oidcToken": [
                        "serviceAccountEmail": serviceAccount.email,
                        "audience": audience,
                    ]
                ]
            }
        }

        fileprivate var invocationGrant: Resource? {
            switch self {
            case .cloudRun(let service, let serviceAccount):
                service.invocationGrant(to: serviceAccount)
            case .oidc:
                nil
            }
        }
    }
}

extension GCP.TaskQueue {
    /// Grants enqueue access and, for an authenticated queue, permission to
    /// act as its dispatcher. Use a dedicated dispatcher with minimal permissions.
    @discardableResult
    public func allowEnqueuing(from serviceAccount: GCP.ServiceAccount) -> Self {
        _ = accessGrants(to: serviceAccount)
        return self
    }

    private func enqueuerGrant(for serviceAccount: GCP.ServiceAccount) -> Resource {
        GCP.sharedResource(
            name: "\(queue.chosenName)-enqueuer-\(serviceAccount.resource.chosenName)",
            type: "gcp:cloudtasks:QueueIamMember",
            properties: [
                "project": queue.gcpProjectID,
                "location": queue.output.keyPath("location"),
                "name": name,
                "role": GCP.IAMRole.cloudTasksEnqueuer.rawValue,
                "member": serviceAccount.member,
            ],
            options: GCP.derivedOptions(queue.options),
            context: queue.context
        )
    }
}

extension GCP.TaskQueue: GCPLinkable {
    public var properties: LinkProperties? {
        .init(
            type: "queue",
            name: queue.chosenName,
            properties: [
                "name": queueName,
                "id": queueID,
                "project": queue.gcpProjectID,
                "location": location.rawValue,
            ]
        )
    }

    public func ordersConsumerAfterAccessGrants(_ consumer: Resource) -> Bool {
        // A queue that delivers to the consumer depends on it, so the consumer
        // cannot also wait for the queue's grants.
        switch target {
        case nil:
            true
        case .cloudRun(let service, _):
            service.service.output.description != consumer.output.description
        case .oidc(_, let audience):
            !GCP.references(audience, consumer)
        }
    }

    public func accessGrants(to serviceAccount: GCP.ServiceAccount) -> [any ResourceProvider] {
        let enqueue = enqueuerGrant(for: serviceAccount)
        guard let target else { return [enqueue] }
        // CreateTask checks actAs even when the queue supplies the OIDC token.
        // Scope it to this dispatcher, shared across queues with the same producer.
        let actAs = target.dispatcher.serviceAccountRole(.serviceAccountUser, to: serviceAccount.member)
        return [enqueue, actAs]
    }
}
