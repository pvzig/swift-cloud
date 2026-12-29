import CloudCore

extension GCP {
    /// A continuously running Cloud Run worker pool for pull-based workloads.
    public struct CloudRunWorkerPool: GCPComponent {
        public let workerPool: Resource
        public let serviceAccount: ServiceAccount?
        public let environment: Environment

        public var name: Output<String> {
            workerPool.name
        }

        public init(
            _ name: String,
            image: any Input<String>,
            serviceAccount: ServiceAccount? = nil,
            location: Region? = nil,
            scaling: Scaling = .manual(instanceCount: 1),
            cpu: Int = 1,
            memory: String = "512Mi",
            environment: [String: any Input<String>] = [:],
            secretEnvironment: [CloudRunService.SecretEnvironmentVariable] = [],
            command: [String] = [],
            arguments: [String] = [],
            volumeMounts: [CloudRunService.VolumeMount] = [],
            volumes: [CloudRunService.Volume] = [],
            vpc: VPC? = nil,
            vpcEgress: CloudRunService.VPCEgress = .privateRangesOnly,
            deletionProtection: Bool = false,
            options: Resource.Options? = nil,
            context: Context = .current
        ) {
            CloudRunService.validateResourceLimits(cpu: cpu, memory: memory, alwaysAllocated: true)
            scaling.validate()
            CloudRunService.validateEnvironment(environment, secrets: secretEnvironment)
            let region = CloudRunService.resolvedRegion(location, vpc: vpc, options: options, context: context)

            self.serviceAccount = serviceAccount
            self.environment = Environment(environment, shape: .nameValueList, context: context)

            workerPool = Resource(
                name: name,
                type: "gcp:cloudrunv2:WorkerPool",
                properties: [
                    "project": GCP.projectID(options: options, context: context),
                    "name": tokenize(context.gcpStage, name, maxLength: 49),
                    "location": region.rawValue,
                    "deletionProtection": deletionProtection,
                    "launchStage": scaling.launchStage,
                    "scaling": scaling.properties,
                    "template": [
                        "serviceAccount": AnyEncodable(serviceAccount?.email),
                        "containers": [
                            CloudRunService.containerProperties(
                                name: "worker",
                                image: image,
                                cpu: cpu,
                                memory: memory,
                                environment: AnyEncodable(
                                    CloudRunEnvironment(
                                        environment: self.environment,
                                        secrets: secretEnvironment,
                                        context: context
                                    )
                                ),
                                command: command,
                                arguments: arguments,
                                volumeMounts: volumeMounts,
                                context: context
                            )
                        ],
                        "volumes": volumes.map(\.properties),
                        "vpcAccess": CloudRunService.vpcAccessProperties(vpc, egress: vpcEgress),
                    ],
                ],
                options: options,
                context: context
            )
        }
    }
}

extension GCP.CloudRunWorkerPool {
    public enum Scaling: Sendable {
        /// Cloud Run's preview requires at least one instance. Pulumi GCP
        /// 9.33.0 also sends manualInstanceCount=0, which the API rejects
        /// even when that field is omitted from the Swift definition.
        @available(
            *, deprecated,
            message:
                "Pulumi GCP cannot deploy automatic worker scaling. Use .manual(instanceCount:) until the provider supports it."
        )
        case automatic(minimumInstances: Int = 1, maximumInstances: Int)
        case manual(instanceCount: Int)

        fileprivate var launchStage: String? {
            switch self {
            case .automatic: "BETA"
            case .manual: nil
            }
        }

        fileprivate var properties: AnyEncodable {
            switch self {
            case .automatic(let minimumInstances, let maximumInstances):
                [
                    "scalingMode": "AUTOMATIC",
                    "minInstanceCount": minimumInstances,
                    "maxInstanceCount": maximumInstances,
                ]
            case .manual(let instanceCount):
                [
                    "scalingMode": "MANUAL",
                    "manualInstanceCount": instanceCount,
                ]
            }
        }

        fileprivate func validate() {
            switch self {
            case .automatic(let minimumInstances, let maximumInstances):
                precondition(minimumInstances >= 1, "CPU autoscaling requires at least one worker instance")
                precondition(maximumInstances >= 1, "maximumInstances must be at least one")
                precondition(
                    minimumInstances <= maximumInstances,
                    "minimumInstances must not exceed maximumInstances"
                )
            case .manual(let instanceCount):
                precondition(instanceCount >= 0, "instanceCount must not be negative")
            }
        }
    }
}

extension GCP.CloudRunWorkerPool: EnvironmentProvider, GCPRoleProvider {
    public var gcpResource: Resource {
        workerPool
    }

    public var gcpServiceAccount: GCP.ServiceAccount {
        guard let serviceAccount else {
            preconditionFailure("Linking a Cloud Run worker pool requires an explicit service account")
        }
        return serviceAccount
    }

}
