import CloudCore

extension GCP {
    /// A global HTTPS load balancer for one Cloud Run service.
    ///
    /// Use Cloud Run's `internalLoadBalancer` ingress mode to prevent direct
    /// public access through the service's `run.app` hostname. Google-managed
    /// certificates become active after the generated DNS record resolves.
    public struct HTTPSLoadBalancer: GCPComponent {
        public let networkEndpointGroup: Resource
        public let backendService: Resource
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
            service: CloudRunService,
            domainName: DomainName,
            cdn: CDN = .disabled,
            requestLogging: RequestLogging = .disabled,
            options: Resource.Options? = nil,
            context: Context = .current
        ) {
            requestLogging.validate()
            self.domainName = domainName
            (networkEndpointGroup, backendService) = GCP.cloudRunBackend(
                name,
                physicalName: [name],
                service: service,
                cdn: cdn,
                logging: requestLogging,
                options: options,
                context: context
            )

            urlMap = Resource(
                name: "\(name)-url-map",
                type: "gcp:compute:URLMap",
                properties: [
                    "project": GCP.projectID(options: options, context: context),
                    "name": tokenize(context.gcpStage, name, "url-map", maxLength: 63),
                    "defaultService": backendService.id,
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

extension GCP.HTTPSLoadBalancer {
    public enum CDN: Sendable {
        case disabled
        case enabled(defaultTTL: Duration = .seconds(3600), maximumTTL: Duration = .seconds(86_400))

        var isEnabled: Bool {
            switch self {
            case .disabled: false
            case .enabled: true
            }
        }

        var properties: AnyEncodable? {
            switch self {
            case .disabled:
                nil
            case .enabled(let defaultTTL, let maximumTTL):
                [
                    "cacheMode": "CACHE_ALL_STATIC",
                    "defaultTtl": defaultTTL.components.seconds,
                    "maxTtl": maximumTTL.components.seconds,
                    "negativeCaching": true,
                    "serveWhileStale": 86_400,
                    // The provider requires either this field or a cache-key policy.
                    "signedUrlCacheMaxAgeSec": 0,
                ]
            }
        }
    }
}
