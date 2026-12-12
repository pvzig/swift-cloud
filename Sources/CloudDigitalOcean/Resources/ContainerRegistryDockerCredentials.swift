extension DigitalOcean {
    public struct ContainerRegistryDockerCredentials: DigitalOceanResourceProvider {
        public let resource: Resource

        public var dockerCredentials: Output<String> {
            resource.output.keyPath("dockerCredentials")
        }

        init(registry: DigitalOcean.ContainerRegistry) {
            resource = .shared(
                name: "\(registry.resource.chosenName)-docker-credentials",
                type: "digitalocean:ContainerRegistryDockerCredentials",
                properties: ["registryName": registry.name, "write": true],
                options: registry.resource.options,
                context: registry.resource.context
            )
        }

        public init(
            _ name: String,
            registryName: any Input<String>,
            options: Resource.Options? = nil,
            context: Context = .current
        ) {
            self.resource = .init(
                name: "\(name)-docker-credentials",
                type: "digitalocean:ContainerRegistryDockerCredentials",
                properties: [
                    "registryName": registryName,
                    "write": true,
                ],
                options: options,
                context: context
            )
        }
    }
}
