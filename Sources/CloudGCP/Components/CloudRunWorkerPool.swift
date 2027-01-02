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
            scaling.validate()
            self.serviceAccount = serviceAccount
            let workload = CloudRunWorkload(
                name: "worker", image: image, serviceAccount: serviceAccount, location: location,
                cpu: cpu, memory: memory, environment: environment, secrets: secretEnvironment,
                command: command, arguments: arguments, volumeMounts: volumeMounts, volumes: volumes,
                vpc: vpc, vpcEgress: vpcEgress, options: options, context: context)
            self.environment = workload.environment

            workerPool = Resource(
                name: name,
                type: "gcp:cloudrunv2:WorkerPool",
                properties: [
                    "project": GCP.projectID(options: options, context: context),
                    "name": tokenize(context.gcpStage, name, maxLength: 49),
                    "location": workload.region.rawValue,
                    "deletionProtection": deletionProtection,
                    "launchStage": scaling.launchStage,
                    "scaling": scaling.properties,
                    "template": workload.template,
                ],
                options: options,
                context: context
            )
            if case .automatic = scaling {
                context.store.usePlugin(.gcpAutomaticWorker, insteadOf: .gcp, for: workerPool)
            }
        }
    }
}

extension GCP.CloudRunWorkerPool {
    public enum Scaling: Sendable {
        /// Scale on CPU utilization (Preview). At least one instance must stay running.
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
