import CloudCore

extension GCP {
    public struct CloudRunService: GCPComponent {
        public let service: Resource
        public let serviceAccount: ServiceAccount?
        public let environment: Environment
        public let ingress: Ingress

        public var name: Output<String> {
            service.name
        }

        public var url: Output<String> {
            service.output.keyPath("uri")
        }

        /// The region this service was deployed to.
        ///
        /// Regional resources that must co-locate with the service, such as
        /// serverless network endpoint groups, should read this rather than
        /// assuming the project's default region.
        public var location: Output<String> {
            service.output.keyPath("location")
        }

        /// Cloud Run injects `PORT` into the container from `containerPort`, and
        /// rejects deployments that set it explicitly, so it is not added to the
        /// environment here.
        public init(
            _ name: String,
            image: any Input<String>,
            serviceAccount: ServiceAccount? = nil,
            location: Region? = nil,
            port: Int = 8080,
            protocol containerProtocol: ContainerProtocol = .http1,
            cpu: Int = 1,
            memory: String = "512Mi",
            cpuAllocation: CPUAllocation = .requestOnly,
            requestConcurrency: Int = 80,
            timeout: Duration = .seconds(300),
            scaling: Scaling = .init(maximumInstances: 10),
            ingress: Ingress = .all,
            vpc: VPC? = nil,
            vpcEgress: VPCEgress = .privateRangesOnly,
            environment: [String: any Input<String>] = [:],
            secretEnvironment: [SecretEnvironmentVariable] = [],
            command: [String] = [],
            arguments: [String] = [],
            applicationDependencies: [String] = [],
            applicationVolumeMounts: [VolumeMount] = [],
            sidecars: [Sidecar] = [],
            volumes: [Volume] = [],
            publicAccess: Bool = false,
            deletionProtection: Bool = false,
            options: Resource.Options? = nil,
            context: Context = .current
        ) {
            precondition((1...65_535).contains(port), "port must be a valid TCP port")
            precondition((1...1_000).contains(requestConcurrency), "requestConcurrency must be between 1 and 1000")
            Self.validateStartupOrder(applicationDependencies, sidecars: sidecars)
            Self.validateResourceLimits(
                cpu: cpu, memory: memory, alwaysAllocated: cpuAllocation == .always, sidecars: sidecars)
            precondition(
                (.seconds(1)...Duration.seconds(3_600)).contains(timeout),
                "timeout must be between 1 and 3600 seconds"
            )
            precondition(scaling.minimumInstances >= 0, "minimumInstances must not be negative")
            precondition(scaling.maximumInstances >= 1, "maximumInstances must be at least one")
            precondition(
                scaling.minimumInstances <= scaling.maximumInstances,
                "minimumInstances must not exceed maximumInstances"
            )
            Self.validateEnvironment(environment, secrets: secretEnvironment)
            let region = Self.resolvedRegion(location, vpc: vpc, options: options, context: context)

            self.serviceAccount = serviceAccount
            self.environment = Environment(environment, shape: .nameValueList, context: context)
            self.ingress = ingress

            let applicationContainer = Self.containerProperties(
                name: "app",
                image: image,
                port: port,
                containerProtocol: containerProtocol,
                cpu: cpu,
                memory: memory,
                cpuAllocation: cpuAllocation,
                environment: AnyEncodable(
                    CloudRunEnvironment(
                        environment: self.environment,
                        secrets: secretEnvironment,
                        references: context.store.references
                    )
                ),
                command: command,
                arguments: arguments,
                dependencies: applicationDependencies,
                volumeMounts: applicationVolumeMounts,
                context: context
            )

            let serviceName = tokenize(context.gcpStage, name, maxLength: 49)
            service = Resource(
                name: name,
                type: "gcp:cloudrunv2:Service",
                properties: [
                    "project": GCP.projectID(options: options, context: context),
                    "name": serviceName,
                    "location": region.rawValue,
                    "ingress": ingress.rawValue,
                    "deletionProtection": deletionProtection,
                    "template": [
                        "serviceAccount": AnyEncodable(serviceAccount?.email),
                        "maxInstanceRequestConcurrency": requestConcurrency,
                        "timeout": timeout.protobufString,
                        "scaling": [
                            "minInstanceCount": scaling.minimumInstances,
                            "maxInstanceCount": scaling.maximumInstances,
                        ],
                        "containers": [applicationContainer] + sidecars.map { $0.properties(context: context) },
                        "volumes": volumes.map(\.properties),
                        "vpcAccess": Self.vpcAccessProperties(vpc, egress: vpcEgress),
                    ],
                    "traffics": [
                        [
                            "percent": 100,
                            "type": "TRAFFIC_TARGET_ALLOCATION_TYPE_LATEST",
                        ]
                    ],
                ],
                options: options,
                context: context
            )

            if publicAccess {
                makePublic()
            }
        }
    }
}

extension GCP.CloudRunService {
    private static func validateStartupOrder(_ applicationDependencies: [String], sidecars: [Sidecar]) {
        precondition(sidecars.count < 10, "Cloud Run allows up to 10 containers, including the application")
        guard !sidecars.isEmpty || !applicationDependencies.isEmpty else { return }

        // Cloud Run provides the ingress container's startup probe. Only
        // sidecars that other containers depend on need an explicit probe.
        var dependencies = ["app": applicationDependencies]
        var probed: Set<String> = ["app"]
        for sidecar in sidecars {
            precondition(dependencies[sidecar.name] == nil, "Duplicate Cloud Run container name: \(sidecar.name)")
            dependencies[sidecar.name] = sidecar.dependencies
            if sidecar.startupProbe != nil {
                probed.insert(sidecar.name)
            }
        }
        for name in dependencies.values.joined() {
            precondition(dependencies[name] != nil, "Unknown Cloud Run container dependency: \(name)")
            precondition(probed.contains(name), "Cloud Run dependency \(name) requires a startup probe")
        }

        // At most ten containers. Repeatedly remove containers whose
        // dependencies have all started, leaving only cycles and their dependents.
        while !dependencies.isEmpty {
            let ready = dependencies.filter { _, prerequisites in
                prerequisites.allSatisfy { dependencies[$0] == nil }
            }
            precondition(!ready.isEmpty, "Cloud Run container dependencies contain a cycle")
            for name in ready.keys {
                dependencies.removeValue(forKey: name)
            }
        }
    }

    public enum ContainerProtocol: String, Sendable {
        case http1
        case http2 = "h2c"
    }

    public enum CPUAllocation: Sendable {
        case requestOnly
        case always

        var isIdleBetweenRequests: Bool {
            switch self {
            case .requestOnly:
                true
            case .always:
                false
            }
        }
    }

    public enum Ingress: String, Equatable, Sendable {
        case all = "INGRESS_TRAFFIC_ALL"
        case internalOnly = "INGRESS_TRAFFIC_INTERNAL_ONLY"
        case internalLoadBalancer = "INGRESS_TRAFFIC_INTERNAL_LOAD_BALANCER"
    }

    public enum VPCEgress: String, Sendable {
        case allTraffic = "ALL_TRAFFIC"
        case privateRangesOnly = "PRIVATE_RANGES_ONLY"
    }

    public struct Scaling: Sendable {
        public let minimumInstances: Int
        public let maximumInstances: Int

        public init(minimumInstances: Int = 0, maximumInstances: Int) {
            self.minimumInstances = minimumInstances
            self.maximumInstances = maximumInstances
        }
    }
}

extension GCP.CloudRunService {
    public struct SecretEnvironmentVariable: Sendable {
        public let name: String
        public let secret: any Input<String>
        public let version: any Input<String>

        public init(
            _ name: String,
            secret: any Input<String>,
            version: any Input<String> = "latest"
        ) {
            self.name = name
            self.secret = secret
            self.version = version
        }

        var properties: AnyEncodable {
            [
                "name": Environment.key(from: name),
                "valueSource": [
                    "secretKeyRef": [
                        "secret": secret,
                        "version": version,
                    ]
                ],
            ]
        }

    }
}

extension GCP.CloudRunService {
    public struct VolumeMount: Sendable {
        public let name: String
        public let path: String

        public init(_ name: String, path: String) {
            self.name = name
            self.path = path
        }

        var properties: AnyEncodable {
            [
                "name": name,
                "mountPath": path,
            ]
        }
    }

    public struct SecretVolumeItem: Sendable {
        public let version: any Input<String>
        public let path: String

        public init(version: any Input<String> = "latest", path: String) {
            self.version = version
            self.path = path
        }

        var properties: AnyEncodable {
            [
                "version": version,
                "path": path,
            ]
        }
    }

    public enum Volume: Sendable {
        case cloudSQL(name: String, instances: [any Input<String>])
        case secret(name: String, secret: any Input<String>, items: [SecretVolumeItem])

        var properties: AnyEncodable {
            switch self {
            case .cloudSQL(let name, let instances):
                [
                    "name": name,
                    "cloudSqlInstance": [
                        "instances": instances.map(AnyEncodable.init)
                    ],
                ]
            case .secret(let name, let secret, let items):
                [
                    "name": name,
                    "secret": [
                        "secret": secret,
                        "items": items.map(\.properties),
                    ],
                ]
            }
        }
    }
}

extension GCP.CloudRunService {
    public enum Probe: Sendable {
        case grpc(port: Int, service: String? = nil)
        case http(path: String, port: Int)
        case tcp(port: Int)

        fileprivate var properties: AnyEncodable {
            switch self {
            case .grpc(let port, let service):
                ["grpc": ["port": port, "service": AnyEncodable(service)]]
            case .http(let path, let port):
                ["httpGet": ["path": path, "port": port]]
            case .tcp(let port):
                ["tcpSocket": ["port": port]]
            }
        }
    }

    public struct Sidecar: Sendable {
        public let name: String
        public let image: any Input<String>
        public let cpu: Int
        public let memory: String
        public let cpuAllocation: CPUAllocation
        public let environment: [String: any Input<String>]
        public let secretEnvironment: [SecretEnvironmentVariable]
        public let arguments: [String]
        public let dependencies: [String]
        public let volumeMounts: [VolumeMount]
        public let startupProbe: Probe?
        public let livenessProbe: Probe?

        public init(
            _ name: String,
            image: any Input<String>,
            cpu: Int = 1,
            memory: String = "512Mi",
            cpuAllocation: CPUAllocation = .requestOnly,
            environment: [String: any Input<String>] = [:],
            secretEnvironment: [SecretEnvironmentVariable] = [],
            arguments: [String] = [],
            dependencies: [String] = [],
            volumeMounts: [VolumeMount] = [],
            startupProbe: Probe? = nil,
            livenessProbe: Probe? = nil
        ) {
            // An empty name lets Cloud Run assign one.
            precondition(
                name.isEmpty || name.wholeMatch(of: /[a-z0-9](?:[a-z0-9.-]{0,61}[a-z0-9])?/) != nil,
                "Sidecar names must be at most 63 lowercase letters, digits, dots or hyphens, starting and ending with a letter or digit"
            )
            GCP.CloudRunService.validateResourceLimits(cpu: cpu, memory: memory)
            GCP.CloudRunService.validateEnvironment(environment, secrets: secretEnvironment, sidecar: true)

            self.name = name
            self.image = image
            self.cpu = cpu
            self.memory = memory
            self.cpuAllocation = cpuAllocation
            self.environment = environment
            self.secretEnvironment = secretEnvironment
            self.arguments = arguments
            self.dependencies = dependencies
            self.volumeMounts = volumeMounts
            self.startupProbe = startupProbe
            self.livenessProbe = livenessProbe
        }

        fileprivate func properties(context: Context) -> AnyEncodable {
            GCP.CloudRunService.containerProperties(
                name: name,
                image: image,
                port: nil,
                containerProtocol: .http1,
                cpu: cpu,
                memory: memory,
                cpuAllocation: cpuAllocation,
                environment: GCP.CloudRunService.environmentProperties(
                    environment,
                    secrets: secretEnvironment,
                    keysAreNormalized: false,
                    references: context.store.references
                ),
                command: [],
                arguments: arguments,
                dependencies: dependencies,
                volumeMounts: volumeMounts,
                startupProbe: startupProbe,
                livenessProbe: livenessProbe,
                context: context
            )
        }
    }
}

extension GCP.CloudRunService {
    @discardableResult
    public func allowInvocation(from serviceAccount: GCP.ServiceAccount) -> Self {
        _ = invocationGrant(to: serviceAccount)
        return self
    }

    /// Delivery resources wait for the binding before they can send traffic.
    func invocationGrant(to serviceAccount: GCP.ServiceAccount) -> Resource {
        invocationGrant(
            member: serviceAccount.member,
            bindingName: serviceAccount.resource.chosenName
        )
    }

    /// Keep a caller-supplied path separate from the authority of the service URL.
    func requestPath(_ path: String) -> String {
        let separator = path.isEmpty || path.hasPrefix("/") ? "" : "/"
        return GCP.literal(separator + path, context: service.context)
    }

    @discardableResult
    public func makePublic() -> Self {
        _ = invocationGrant(member: "allUsers", bindingName: "public")
        return self
    }

    private func invocationGrant(
        member: any Input<String>,
        bindingName: String
    ) -> Resource {
        GCP.sharedResource(
            name: "\(service.chosenName)-invoker-\(bindingName)",
            type: "gcp:cloudrunv2:ServiceIamMember",
            properties: [
                "project": service.gcpProjectID,
                "location": service.output.keyPath("location"),
                "name": service.name,
                "role": GCP.IAMRole.runInvoker.rawValue,
                "member": member,
            ],
            options: GCP.derivedOptions(service.options),
            context: service.context
        )
    }
}

extension GCP.CloudRunService {
    /// One container in any Cloud Run workload shape.
    ///
    /// `cpuAllocation` applies only to services; jobs and worker pools have no
    /// request-driven CPU throttling and omit it.
    static func containerProperties(
        name: String,
        image: any Input<String>,
        port: Int? = nil,
        containerProtocol: ContainerProtocol = .http1,
        cpu: Int,
        memory: String,
        cpuAllocation: CPUAllocation? = nil,
        environment: AnyEncodable,
        command: [String],
        arguments: [String],
        dependencies: [String] = [],
        volumeMounts: [VolumeMount],
        startupProbe: Probe? = nil,
        livenessProbe: Probe? = nil,
        context: Context
    ) -> AnyEncodable {
        // Job and worker pool containers lack some service-only fields, such as
        // ports and liveness probes, so only fields with values are emitted.
        var resources: [String: AnyEncodable] = [
            "limits": [
                "cpu": "\(cpu)",
                "memory": memory,
            ]
        ]
        if let cpuAllocation {
            resources["cpuIdle"] = AnyEncodable(cpuAllocation.isIdleBetweenRequests)
        }
        var container: [String: AnyEncodable] = [
            "name": AnyEncodable(name),
            "image": AnyEncodable(image),
            "args": AnyEncodable(GCP.literal(arguments, context: context)),
            "resources": AnyEncodable(resources),
            "envs": environment,
            "volumeMounts": AnyEncodable(volumeMounts.map(\.properties)),
        ]
        if command.isEmpty == false {
            container["commands"] = AnyEncodable(GCP.literal(command, context: context))
        }
        if dependencies.isEmpty == false {
            container["dependsOns"] = AnyEncodable(dependencies)
        }
        if let port {
            container["ports"] = [
                "name": containerProtocol.rawValue,
                "containerPort": port,
            ]
        }
        if let startupProbe {
            container["startupProbe"] = startupProbe.properties
        }
        if let livenessProbe {
            container["livenessProbe"] = livenessProbe.properties
        }
        return AnyEncodable(container)
    }

    /// The region for a Cloud Run workload.
    ///
    /// Direct VPC egress only attaches to a subnet in the workload's own region,
    /// so a workload with a VPC runs in the VPC's region.
    static func resolvedRegion(
        _ location: GCP.Region?,
        vpc: GCP.VPC?,
        options: Resource.Options?,
        context: Context
    ) -> GCP.Region {
        guard let vpc else {
            return GCP.resolvedRegion(location, options: options, context: context)
        }
        precondition(
            location == nil || location == vpc.location,
            "Cloud Run workloads with Direct VPC egress must run in the VPC's region (\(vpc.location.rawValue))"
        )
        return vpc.location
    }

    /// The `vpcAccess` block, shared by every Cloud Run workload shape.
    static func vpcAccessProperties(_ vpc: GCP.VPC?, egress: VPCEgress) -> AnyEncodable {
        AnyEncodable(
            vpc.map {
                [
                    "egress": egress.rawValue,
                    "networkInterfaces": [
                        [
                            "network": $0.network.id,
                            "subnetwork": $0.subnetwork.id,
                        ]
                    ],
                ]
            }
        )
    }

    static func environmentProperties(
        _ environment: [String: any Input<String>],
        secrets: [SecretEnvironmentVariable],
        keysAreNormalized: Bool = true,
        references: Store.References
    ) -> AnyEncodable {
        // Literal keys and secret names normalize through the same tokenizer, so
        // distinct inputs can land on one name. Cloud Run rejects duplicate env
        // names outright, and a secret is the more specific declaration, so it wins.
        var claimedNames = Set(secrets.map { Environment.key(from: $0.name) })
        let literalEnvironment =
            environment
            .map {
                (
                    name: keysAreNormalized
                        ? $0.key
                        : Environment.key(from: $0.key),
                    value: $0.value
                )
            }
            .sorted { $0.name < $1.name }
            .filter { claimedNames.insert($0.name).inserted }
            .map { AnyEncodable(["name": $0.name, "value": GCP.literal($0.value, references: references)]) }
        return AnyEncodable(literalEnvironment + secrets.map(\.properties))
    }

    /// Only a non-ingress sidecar can set its own PORT.
    static func isValidEnvironmentName(_ name: String, sidecar: Bool = false) -> Bool {
        switch name {
        case "", "K_SERVICE", "K_REVISION", "K_CONFIGURATION", "CLOUD_RUN_JOB", "CLOUD_RUN_EXECUTION",
            "CLOUD_RUN_TASK_INDEX", "CLOUD_RUN_TASK_ATTEMPT", "CLOUD_RUN_TASK_COUNT":
            false
        case "PORT":
            sidecar
        default:
            true
        }
    }

    static func validateEnvironment(
        _ environment: [String: any Input<String>],
        secrets: [SecretEnvironmentVariable],
        sidecar: Bool = false
    ) {
        let secretNames = secrets.map { Environment.key(from: $0.name) }
        for name in secretNames {
            precondition(
                isValidEnvironmentName(name, sidecar: sidecar), "Invalid or reserved Cloud Run variable: \(name)")
        }
        precondition(
            Set(secretNames).count == secretNames.count,
            "secretEnvironment names must be unique after normalization"
        )
        var keysByName: [String: String] = [:]
        for key in environment.keys.sorted() {
            let name = Environment.key(from: key)
            precondition(
                isValidEnvironmentName(name, sidecar: sidecar), "Invalid or reserved Cloud Run variable: \(name)")
            if let existing = keysByName[name] {
                preconditionFailure(
                    "environment keys \"\(existing)\" and \"\(key)\" both become \(name)"
                )
            }
            keysByName[name] = key
        }
    }

    static func validateResourceLimits(
        cpu: Int, memory: String, alwaysAllocated: Bool = false, sidecars: [Sidecar] = []
    ) {
        precondition([1, 2, 4, 6, 8].contains(cpu), "cpu must be one of 1, 2, 4, 6, or 8")
        precondition(
            sidecars.reduce(cpu) { $0 + $1.cpu } <= 8,
            "Cloud Run allows at most 8 CPUs across the application and all sidecars"
        )
        let minimumMemoryMiB: Double =
            switch cpu {
            case 1, 2: 128
            case 4: 2_048
            case 6, 8: 4_096
            default: preconditionFailure("unsupported Cloud Run CPU limit")
            }
        guard let memoryMiB = memoryMiB(memory) else {
            preconditionFailure(
                "memory must be a positive quantity such as 512Mi, 1Gi, 0.5Gi, or 1G"
            )
        }
        precondition(
            memoryMiB >= minimumMemoryMiB,
            "\(cpu) Cloud Run CPUs require at least \(Int(minimumMemoryMiB))Mi of memory"
        )
        precondition(memoryMiB <= Double(cpu * 4_096), "\(cpu) Cloud Run CPUs support at most \(cpu * 4)Gi of memory")
        if alwaysAllocated {
            // The 512 MiB floor applies to the entire instance. Each sidecar
            // has already validated its own per-container CPU and memory limits.
            let total = sidecars.reduce(memoryMiB) { $0 + (Self.memoryMiB($1.memory) ?? 0) }
            precondition(total >= 512, "Always-allocated Cloud Run CPU requires at least 512Mi of total memory")
        }
    }

    /// Parses a Kubernetes-style quantity, which Cloud Run accepts with binary
    /// (`Ki`, `Mi`, `Gi`, `Ti`) or decimal (`k`, `M`, `G`, `T`) suffixes and a
    /// fractional value.
    static func memoryMiB(_ quantity: String) -> Double? {
        let mebibyte = 1_048_576.0
        let units: [(suffix: String, bytes: Double)] = [
            ("Ki", 1_024),
            ("Mi", mebibyte),
            ("Gi", mebibyte * 1_024),
            ("Ti", mebibyte * 1_048_576),
            ("k", 1e3),
            ("M", 1e6),
            ("G", 1e9),
            ("T", 1e12),
        ]
        guard let unit = units.first(where: { quantity.hasSuffix($0.suffix) }) else {
            return nil
        }
        let number = quantity.dropLast(unit.suffix.count)
        guard number.allSatisfy({ $0.isNumber || $0 == "." }),
            let value = Double(number), value > 0, value.isFinite
        else {
            return nil
        }
        return value * unit.bytes / mebibyte
    }
}

struct CloudRunEnvironment: Encodable, Sendable {
    let environment: Environment
    let secrets: [GCP.CloudRunService.SecretEnvironmentVariable]
    let references: Store.References

    func encode(to encoder: Encoder) throws {
        // A caller can also add entries through the mutable environment after init.
        let values = environment.values
        if let name = values.keys.first(where: { !GCP.CloudRunService.isValidEnvironmentName($0) }) {
            throw EncodingError.invalidValue(
                name,
                .init(
                    codingPath: encoder.codingPath, debugDescription: "Invalid or reserved Cloud Run variable: \(name)")
            )
        }
        try GCP.CloudRunService.environmentProperties(
            values,
            secrets: secrets,
            references: references
        ).encode(to: encoder)
    }
}

extension GCP.CloudRunService: EnvironmentProvider, GCPRoleProvider {
    public var gcpResource: Resource {
        service
    }

    public var gcpServiceAccount: GCP.ServiceAccount {
        guard let serviceAccount else {
            preconditionFailure("Linking a Cloud Run service requires an explicit service account")
        }
        return serviceAccount
    }

}
