import CloudCore

extension GCP {
    /// A containerized Cloud Run workload that runs to completion.
    public struct CloudRunJob: GCPComponent {
        public let job: Resource
        public let serviceAccount: ServiceAccount?
        public let environment: Environment
        public let jobName: String
        public let location: Region

        /// Canonical job identifier, known before deployment.
        public var id: String {
            "projects/\(job.gcpProjectID)/locations/\(location.rawValue)/jobs/\(jobName)"
        }

        public var name: Output<String> {
            job.name
        }

        public var runURI: Output<String> {
            let location = job.output.keyPath("location") as Output<String>
            return
                "https://run.googleapis.com/v2/projects/\(job.gcpProjectID)/locations/\(location)/jobs/\(name):run"
        }

        public init(
            _ name: String,
            image: any Input<String>,
            serviceAccount: ServiceAccount? = nil,
            location: Region? = nil,
            taskCount: Int = 1,
            parallelism: Int = 1,
            maximumRetries: Int = 3,
            timeout: Duration = .seconds(600),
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
            precondition((1...10_000).contains(taskCount), "taskCount must be between 1 and 10000")
            precondition((1...taskCount).contains(parallelism), "parallelism must be between 1 and taskCount")
            precondition((0...10).contains(maximumRetries), "maximumRetries must be between 0 and 10")
            precondition(
                (.seconds(1)...Duration.seconds(604_800)).contains(timeout),
                "timeout must be between 1 second and 7 days"
            )
            CloudRunService.validateResourceLimits(cpu: cpu, memory: memory, alwaysAllocated: true)
            CloudRunService.validateEnvironment(environment, secrets: secretEnvironment)
            let region = CloudRunService.resolvedRegion(location, vpc: vpc, options: options, context: context)

            self.serviceAccount = serviceAccount
            self.environment = Environment(environment, shape: .nameValueList, context: context)

            self.location = region
            jobName = tokenize(context.gcpStage, name, maxLength: 49)
            job = Resource(
                name: name,
                type: "gcp:cloudrunv2:Job",
                properties: [
                    "project": GCP.projectID(options: options, context: context),
                    "name": jobName,
                    "location": region.rawValue,
                    "deletionProtection": deletionProtection,
                    "template": [
                        "taskCount": taskCount,
                        "parallelism": parallelism,
                        "template": [
                            "serviceAccount": AnyEncodable(serviceAccount?.email),
                            "maxRetries": maximumRetries,
                            "timeout": timeout.protobufString,
                            "containers": [
                                CloudRunService.containerProperties(
                                    name: "job",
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
                ],
                options: options,
                context: context
            )
        }
    }
}

extension GCP.CloudRunJob {
    /// Grants a service account permission to execute this job.
    ///
    /// - Parameter withOverrides: Whether executions may override the job's
    ///   arguments, environment, task count, or timeout, which requires
    ///   `run.jobs.runWithOverrides` in addition to `run.jobs.run`.
    @discardableResult
    public func allowExecution(
        from serviceAccount: GCP.ServiceAccount,
        withOverrides: Bool = false
    ) -> Self {
        _ = executionGrant(to: serviceAccount, withOverrides: withOverrides)
        return self
    }

    func executionGrant(
        to serviceAccount: GCP.ServiceAccount,
        withOverrides: Bool = false
    ) -> Resource {
        let role: GCP.IAMRole = withOverrides ? .runJobsExecutorWithOverrides : .runInvoker
        let bindingName = withOverrides ? "executor-with-overrides" : "invoker"
        return GCP.sharedResource(
            name: "\(job.chosenName)-\(bindingName)-\(serviceAccount.resource.chosenName)",
            type: "gcp:cloudrunv2:JobIamMember",
            properties: [
                "project": job.gcpProjectID,
                "location": job.output.keyPath("location"),
                "name": name,
                "role": role.rawValue,
                "member": serviceAccount.member,
            ],
            options: GCP.derivedOptions(job.options),
            context: job.context
        )
    }
}

extension GCP.CloudRunJob: EnvironmentProvider, GCPRoleProvider {
    public var gcpResource: Resource {
        job
    }

    public var gcpServiceAccount: GCP.ServiceAccount {
        guard let serviceAccount else {
            preconditionFailure("Linking a Cloud Run job requires an explicit service account")
        }
        return serviceAccount
    }

}

extension GCP.CloudRunJob: GCPLinkable {
    public var properties: LinkProperties? {
        .init(
            type: "job",
            name: job.chosenName,
            properties: [
                "name": jobName,
                "id": id,
                "project": job.gcpProjectID,
                "location": location.rawValue,
            ]
        )
    }

    /// Linking grants execution without overrides. Inspection and execution
    /// overrides require separate, explicit permissions.
    public func accessGrants(to serviceAccount: GCP.ServiceAccount) -> [any ResourceProvider] {
        [executionGrant(to: serviceAccount)]
    }
}
