import CloudCore

/// Jobs and worker pools share an always-allocated container template.
/// The workload owns its mutable environment so links added later are encoded.
struct CloudRunWorkload {
    let environment: Environment
    let region: GCP.Region
    let template: [String: AnyEncodable]

    init(
        name: String, image: any Input<String>, serviceAccount: GCP.ServiceAccount?, location: GCP.Region?,
        cpu: Int, memory: String, environment: [String: any Input<String>],
        secrets: [GCP.CloudRunService.SecretEnvironmentVariable], command: [String], arguments: [String],
        volumeMounts: [GCP.CloudRunService.VolumeMount], volumes: [GCP.CloudRunService.Volume],
        vpc: GCP.VPC?, vpcEgress: GCP.CloudRunService.VPCEgress, options: Resource.Options?, context: Context
    ) {
        GCP.CloudRunService.validateResourceLimits(cpu: cpu, memory: memory, alwaysAllocated: true)
        GCP.CloudRunService.validateEnvironment(environment, secrets: secrets)
        region = GCP.CloudRunService.resolvedRegion(location, vpc: vpc, options: options, context: context)
        self.environment = Environment(environment, shape: .nameValueList, context: context)
        let env = CloudRunEnvironment(
            environment: self.environment, secrets: secrets, references: context.store.references)
        let container = GCP.CloudRunService.containerProperties(
            name: name, image: image, cpu: cpu, memory: memory, environment: AnyEncodable(env),
            command: command, arguments: arguments, volumeMounts: volumeMounts, context: context)
        template = [
            "serviceAccount": AnyEncodable(serviceAccount?.email),
            "containers": [container],
            "volumes": AnyEncodable(volumes.map(\.properties)),
            "vpcAccess": GCP.CloudRunService.vpcAccessProperties(vpc, egress: vpcEgress),
        ]
    }
}
