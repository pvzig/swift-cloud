import CloudCore

extension GCP {
    /// A global HTTPS load balancer and Cloud CDN distribution with path-based origins.
    public struct CDN: GCPComponent {
        public let networkEndpointGroups: [Resource]
        public let networkEndpoints: [Resource]
        public let originBackends: [Resource]
        public let urlMap: Resource
        public let certificate: Resource
        public let proxy: Resource
        public let address: Resource
        public let forwardingRule: Resource
        public let dnsRecord: any DNSProviderRecord
        public let domainName: DomainName

        public var name: Output<String> {
            forwardingRule.name
        }

        public var hostname: Output<String> {
            "\(domainName.hostname)"
        }

        public var url: Output<String> {
            "https://\(hostname)"
        }

        public var ipAddress: Output<String> {
            address.output.keyPath("address")
        }

        public init(
            _ name: String,
            origins: [Origin],
            domainName: DomainName,
            policy: HTTPSLoadBalancer.CDN = .enabled(),
            requestLogging: HTTPSLoadBalancer.RequestLogging = .disabled,
            options: Resource.Options? = nil,
            context: Context = .current
        ) {
            guard origins.isEmpty == false else {
                preconditionFailure("a CDN requires at least one origin")
            }
            guard let defaultOriginIndex = origins.firstIndex(where: \.isDefault) else {
                preconditionFailure("a CDN requires one origin with path '*' or '/*'")
            }
            precondition(
                origins.filter(\.isDefault).count == 1,
                "a CDN requires exactly one default origin"
            )
            for origin in origins {
                origin.validate()
            }
            precondition(
                Set(origins.map(\.urlMapPath)).count == origins.count,
                "CDN origin paths must be unique"
            )
            requestLogging.validate()

            self.domainName = domainName
            let projectID = GCP.projectID(options: options, context: context)
            var endpointGroups: [Resource] = []
            var endpoints: [Resource] = []
            var backends: [Resource] = []

            for origin in origins {
                // Origins are named by path rather than position, so reordering
                // them changes nothing and an origin can be removed while the
                // others keep their resources.
                let originID = "origin-\(digest(origin.urlMapPath))"
                let originName = "\(name)-\(originID)"
                let physicalName = tokenize(context.gcpStage, name, originID)

                switch origin.source {
                case .bucket(let bucket):
                    let backend = Resource(
                        name: "\(originName)-backend",
                        type: "gcp:compute:BackendBucket",
                        properties: [
                            "project": projectID,
                            "name": tokenize(physicalName, "backend", maxLength: 63),
                            "bucketName": bucket.name,
                            "enableCdn": policy.isEnabled,
                            "cdnPolicy": policy.properties,
                            "compressionMode": "AUTOMATIC",
                        ],
                        options: options,
                        context: context
                    )
                    backends.append(backend)

                case .cloudRun(let service):
                    let (endpointGroup, backend) = GCP.cloudRunBackend(
                        originName,
                        physicalName: [name, originID],
                        service: service,
                        cdn: policy,
                        logging: requestLogging,
                        options: options,
                        context: context
                    )
                    endpointGroups.append(endpointGroup)
                    backends.append(backend)

                case .external(let hostname, let port, let originProtocol):
                    let endpointGroup = Resource(
                        name: "\(originName)-neg",
                        type: "gcp:compute:GlobalNetworkEndpointGroup",
                        properties: [
                            "project": projectID,
                            "name": tokenize(physicalName, "neg", maxLength: 63),
                            "networkEndpointType": "INTERNET_FQDN_PORT",
                            "defaultPort": port,
                        ],
                        options: options,
                        context: context
                    )
                    endpointGroups.append(endpointGroup)
                    let endpoint = Resource(
                        name: "\(originName)-endpoint",
                        type: "gcp:compute:GlobalNetworkEndpoint",
                        properties: [
                            "project": projectID,
                            "globalNetworkEndpointGroup": endpointGroup.name,
                            "fqdn": hostname,
                            "port": port,
                        ],
                        options: options,
                        context: context
                    )
                    endpoints.append(endpoint)
                    let backend = Resource(
                        name: "\(originName)-backend",
                        type: "gcp:compute:BackendService",
                        properties: [
                            "project": projectID,
                            "name": tokenize(physicalName, "backend", maxLength: 63),
                            "loadBalancingScheme": "EXTERNAL_MANAGED",
                            "protocol": originProtocol.rawValue,
                            "enableCdn": policy.isEnabled,
                            "cdnPolicy": policy.properties,
                            "backends": [["group": endpointGroup.id]],
                            "customRequestHeaders": ["Host: \(hostname)"],
                            "logConfig": requestLogging.properties,
                        ],
                        options: options,
                        context: context,
                        dependsOn: [endpoint]
                    )
                    backends.append(backend)
                }
            }

            networkEndpointGroups = endpointGroups
            networkEndpoints = endpoints
            originBackends = backends
            let defaultBackend = backends[defaultOriginIndex]
            let pathRules = origins.enumerated().compactMap { offset, origin -> AnyEncodable? in
                guard origin.isDefault == false else {
                    return nil
                }
                return [
                    "paths": [origin.urlMapPath],
                    "service": backends[offset].id,
                ]
            }

            urlMap = Resource(
                name: "\(name)-url-map",
                type: "gcp:compute:URLMap",
                properties: [
                    "project": projectID,
                    "name": tokenize(context.gcpStage, name, "url-map", maxLength: 63),
                    "defaultService": defaultBackend.id,
                    "hostRules": [["hosts": [domainName.hostname], "pathMatcher": "origins"]],
                    "pathMatchers": [
                        [
                            "name": "origins",
                            "defaultService": defaultBackend.id,
                            "pathRules": pathRules,
                        ]
                    ],
                ],
                options: options,
                context: context
            )

            let frontend = GCP.HTTPSFrontend(
                name,
                urlMap: urlMap,
                domainName: domainName,
                options: options,
                context: context
            )
            certificate = frontend.certificate
            proxy = frontend.proxy
            address = frontend.address
            forwardingRule = frontend.forwardingRule
            dnsRecord = frontend.dnsRecord
        }
    }
}

extension GCP.CDN {
    public struct Origin: Sendable {
        public let path: String
        public let source: Source

        public static func bucket(_ bucket: GCP.Bucket, path: String) -> Self {
            .init(path: path, source: .bucket(bucket))
        }

        public static func cloudRun(_ service: GCP.CloudRunService, path: String) -> Self {
            .init(path: path, source: .cloudRun(service))
        }

        public static func external(
            hostname: String,
            port: Int = 443,
            protocol originProtocol: OriginProtocol = .https,
            path: String
        ) -> Self {
            .init(
                path: path,
                source: .external(hostname: hostname, port: port, protocol: originProtocol)
            )
        }

        var isDefault: Bool {
            path == "*" || path == "/*"
        }

        var urlMapPath: String {
            guard isDefault == false, path.hasSuffix("/*") == false else {
                return path
            }
            return "\(path.hasSuffix("/") ? String(path.dropLast()) : path)/*"
        }

        fileprivate func validate() {
            precondition(path.isEmpty == false, "CDN origin paths must not be empty")
            precondition(isDefault || path.hasPrefix("/"), "CDN origin paths must begin with '/'")
            if case .external(let hostname, let port, _) = source {
                precondition(hostname.isEmpty == false, "external origin hostnames must not be empty")
                precondition(hostname.contains("://") == false, "external origin hostnames must not include a scheme")
                precondition((1...65_535).contains(port), "external origin ports must be valid TCP ports")
            }
        }
    }

    public enum Source: Sendable {
        case bucket(GCP.Bucket)
        case cloudRun(GCP.CloudRunService)
        case external(hostname: String, port: Int, protocol: OriginProtocol)
    }

    public enum OriginProtocol: String, Sendable {
        case http = "HTTP"
        case https = "HTTPS"
    }
}

extension [GCP.CDN.Origin] {
    public static func bucket(_ bucket: GCP.Bucket) -> Self {
        [.bucket(bucket, path: "*")]
    }

    public static func cloudRun(_ service: GCP.CloudRunService) -> Self {
        [.cloudRun(service, path: "*")]
    }

    public static func external(
        hostname: String,
        port: Int = 443,
        protocol originProtocol: GCP.CDN.OriginProtocol = .https
    ) -> Self {
        [.external(hostname: hostname, port: port, protocol: originProtocol, path: "*")]
    }
}
