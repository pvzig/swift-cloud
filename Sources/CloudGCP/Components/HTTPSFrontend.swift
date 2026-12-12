import CloudCore

extension GCP {
    /// The certificate, HTTPS proxy, address, forwarding rule, and DNS record
    /// that serve a URL map on one hostname. Shared by `HTTPSLoadBalancer` and `CDN`.
    struct HTTPSFrontend {
        let certificate: Resource
        let proxy: Resource
        let address: Resource
        let forwardingRule: Resource
        let dnsRecord: any DNSProviderRecord

        init(
            _ name: String,
            urlMap: Resource,
            domainName: DomainName,
            options: Resource.Options?,
            context: Context
        ) {
            let projectID = GCP.projectID(options: options, context: context)
            // A managed certificate's domains are immutable, and the provider
            // deletes a named certificate before creating its replacement, which
            // fails while the proxy still uses it. Deriving the logical name from
            // the hostname makes a hostname change a new certificate instead: the
            // proxy switches to it, and the old one is deleted afterwards. For a
            // hostname that is only known at deployment, the digest cannot follow
            // the value, so changing it requires removing the frontend first.
            let hostnameDigest = digest(domainName.hostname)
            certificate = Resource(
                name: "\(name)-certificate-\(hostnameDigest)",
                type: "gcp:compute:ManagedSslCertificate",
                properties: [
                    "project": projectID,
                    "name": tokenize(context.gcpStage, name, "certificate", hostnameDigest, maxLength: 63),
                    "managed": ["domains": [domainName.hostname]],
                ],
                options: options,
                context: context
            )

            proxy = Resource(
                name: "\(name)-https-proxy",
                type: "gcp:compute:TargetHttpsProxy",
                properties: [
                    "project": projectID,
                    "name": tokenize(context.gcpStage, name, "https-proxy", maxLength: 63),
                    "urlMap": urlMap.id,
                    "sslCertificates": [certificate.id],
                    "quicOverride": "ENABLE",
                ],
                options: options,
                context: context
            )

            address = Resource(
                name: "\(name)-address",
                type: "gcp:compute:GlobalAddress",
                properties: [
                    "project": projectID,
                    "name": tokenize(context.gcpStage, name, "address", maxLength: 63),
                    "addressType": "EXTERNAL",
                    "ipVersion": "IPV4",
                ],
                options: options,
                context: context
            )

            forwardingRule = Resource(
                name: name,
                type: "gcp:compute:GlobalForwardingRule",
                properties: [
                    "project": projectID,
                    "name": tokenize(context.gcpStage, name, maxLength: 63),
                    "target": proxy.id,
                    "ipAddress": address.output.keyPath("address"),
                    "ipProtocol": "TCP",
                    "portRange": "443",
                    "loadBalancingScheme": "EXTERNAL_MANAGED",
                ],
                options: options,
                context: context
            )

            dnsRecord = domainName.dns.createRecord(
                type: .a,
                name: domainName.hostname,
                target: address.output.keyPath("address"),
                ttl: .seconds(300)
            )
        }
    }

    /// A serverless network endpoint group and external backend service for a
    /// Cloud Run service whose ingress is limited to load balancers.
    static func cloudRunBackend(
        _ name: String,
        physicalName: [String],
        service: CloudRunService,
        cdn: HTTPSLoadBalancer.CDN,
        logging: HTTPSLoadBalancer.RequestLogging,
        options: Resource.Options?,
        context: Context
    ) -> (endpointGroup: Resource, backend: Resource) {
        precondition(
            service.ingress == .internalLoadBalancer,
            "load-balanced Cloud Run services require internalLoadBalancer ingress"
        )
        service.makePublic()
        let projectID = GCP.projectID(options: options, context: context)
        let physicalName = ([context.gcpStage] + physicalName).joined(separator: " ")

        let endpointGroup = Resource(
            name: "\(name)-neg",
            type: "gcp:compute:RegionNetworkEndpointGroup",
            properties: [
                "project": projectID,
                "name": tokenize(physicalName, "neg", maxLength: 63),
                // A serverless NEG must live in the same region as its Cloud Run
                // service, which may not be the project's default region.
                "region": service.location,
                "networkEndpointType": "SERVERLESS",
                "cloudRun": ["service": service.name],
            ],
            options: options,
            context: context
        )

        let backend = Resource(
            name: "\(name)-backend",
            type: "gcp:compute:BackendService",
            properties: [
                "project": projectID,
                "name": tokenize(physicalName, "backend", maxLength: 63),
                "loadBalancingScheme": "EXTERNAL_MANAGED",
                "protocol": "HTTP",
                "enableCdn": cdn.isEnabled,
                "cdnPolicy": cdn.properties,
                "backends": [["group": endpointGroup.id]],
                "logConfig": logging.properties,
            ],
            options: options,
            context: context
        )
        return (endpointGroup, backend)
    }
}

extension GCP.HTTPSLoadBalancer {
    /// Request logging for a load balancer's backend services.
    public enum RequestLogging: Sendable {
        case disabled
        /// Logs this fraction of requests, between 0 and 1.
        case sampled(rate: Double)

        var properties: AnyEncodable {
            switch self {
            case .disabled:
                ["enable": false]
            case .sampled(let rate):
                ["enable": true, "sampleRate": rate]
            }
        }

        func validate() {
            if case .sampled(let rate) = self {
                precondition((0...1).contains(rate), "request log sample rate must be between 0 and 1")
            }
        }
    }
}
