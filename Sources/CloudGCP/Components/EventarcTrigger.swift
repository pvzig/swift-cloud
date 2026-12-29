import CloudCore

extension GCP {
    /// Routes Google Cloud events to a supported Eventarc destination.
    public struct EventarcTrigger: GCPComponent {
        public let trigger: Resource
        public let eventReceiverGrant: Resource
        public let storagePublisherGrant: Resource?

        public var name: Output<String> {
            trigger.name
        }

        public init(
            _ name: String,
            eventType: String,
            target: Target,
            serviceAccount: ServiceAccount,
            criteria: [Criterion] = [],
            transportTopic: Topic? = nil,
            contentType: ContentType = .json,
            location: Region? = nil,
            options: Resource.Options? = nil,
            context: Context = .current
        ) {
            precondition(eventType.isEmpty == false, "eventType must not be empty")
            let isPubSub = eventType == "google.cloud.pubsub.topic.v1.messagePublished"
            precondition(
                transportTopic == nil || isPubSub,
                "a custom transport topic requires the Pub/Sub messagePublished event type"
            )
            precondition(!isPubSub || contentType == .json, "Pub/Sub events use JSON delivery")
            let projectID = GCP.projectID(options: options, context: context)
            // Project-level grants live in the trigger's project and go through the
            // shared project-role owner, so triggers that share an identity do not
            // declare competing bindings.
            eventReceiverGrant = GCP.projectRoleGrant(
                .eventarcEventReceiver,
                member: serviceAccount.member,
                bindingName: serviceAccount.resource.chosenName,
                options: options,
                context: context
            )
            let invocation = target.invocationGrant(to: serviceAccount, options: options, context: context)
            if eventType.hasPrefix("google.cloud.storage.") {
                // Cloud Storage publishes its events to Pub/Sub as its own service
                // agent, which has no primary ServiceIdentity email.
                storagePublisherGrant = GCP.projectRoleGrant(
                    .pubSubPublisher,
                    member: GCP.storageServiceAgentMember(options: options, context: context),
                    bindingName: "storage-service-agent",
                    options: options,
                    context: context
                )
            } else {
                storagePublisherGrant = nil
            }

            let matchingCriteria = [Criterion(attribute: "type", value: eventType)] + criteria
            trigger = Resource(
                name: name,
                type: "gcp:eventarc:Trigger",
                properties: [
                    "project": projectID,
                    "name": tokenize(context.gcpStage, name, maxLength: 63),
                    "location": GCP.resolvedRegion(location, options: options, context: context).rawValue,
                    "serviceAccount": serviceAccount.email,
                    // Pub/Sub rejects even an explicit application/json. Let
                    // Eventarc supply the default for these events.
                    "eventDataContentType": isPubSub ? nil : contentType.rawValue,
                    "matchingCriterias": matchingCriteria.map(\.properties),
                    "destination": target.properties,
                    "transport": transportTopic.map {
                        ["pubsub": ["topic": $0.id]]
                    },
                ],
                options: options,
                context: context,
                dependsOn: [eventReceiverGrant, invocation] + [storagePublisherGrant].compactMap { $0 }
            )
        }
    }
}

extension GCP.EventarcTrigger {
    public enum ContentType: String, Sendable {
        case json = "application/json"
        case protobuf = "application/protobuf"
    }

    public struct Criterion: Sendable {
        public let attribute: String
        public let value: any Input<String>
        public let operatorName: String?

        /// Matches events whose `attribute` equals `value`.
        ///
        /// `value` is matched against the event, so it must be the physical name,
        /// such as a bucket's generated name. Pass an output such as
        /// `bucket.name`, or use ``bucket(_:)``.
        public init(
            attribute: String,
            value: any Input<String>,
            operator operatorName: String? = nil
        ) {
            precondition(attribute.isEmpty == false, "criterion attributes must not be empty")
            if let literal = value as? String {
                precondition(literal.isEmpty == false, "criterion values must not be empty")
            }
            self.attribute = attribute
            self.value = value
            self.operatorName = operatorName
        }

        /// Matches Cloud Storage events from `bucket`.
        public static func bucket(_ bucket: GCP.Bucket) -> Self {
            .init(attribute: "bucket", value: bucket.name)
        }

        fileprivate var properties: AnyEncodable {
            [
                "attribute": attribute,
                "value": value,
                "operator": operatorName,
            ]
        }
    }

    public enum Target: Sendable {
        case cloudRun(GCP.CloudRunService, path: String = "/")
        case workflow(any Input<String>)

        fileprivate var properties: AnyEncodable {
            switch self {
            case .cloudRun(let service, let path):
                [
                    "cloudRunService": [
                        "service": service.name,
                        "region": service.service.output.keyPath("location"),
                        "path": service.requestPath(path),
                    ]
                ]
            case .workflow(let workflow):
                ["workflow": workflow]
            }
        }

        fileprivate func invocationGrant(
            to serviceAccount: GCP.ServiceAccount,
            options: Resource.Options?,
            context: Context
        ) -> Resource {
            switch self {
            case .cloudRun(let service, _):
                service.invocationGrant(to: serviceAccount)
            case .workflow:
                GCP.projectRoleGrant(
                    .workflowsInvoker,
                    member: serviceAccount.member,
                    bindingName: serviceAccount.resource.chosenName,
                    options: options,
                    context: context
                )
            }
        }
    }
}
