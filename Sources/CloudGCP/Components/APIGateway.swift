import CloudCore
import Foundation

extension GCP {
    /// A managed API Gateway deployment backed by OpenAPI or gRPC configuration.
    public struct APIGateway: GCPComponent {
        public let api: Resource
        public let configuration: Resource
        public let gateway: Resource
        public let serviceAccount: ServiceAccount

        public var name: Output<String> {
            gateway.name
        }

        public var hostname: Output<String> {
            gateway.output.keyPath("defaultHostname")
        }

        public var url: Output<String> {
            "https://\(hostname)"
        }

        public init(
            _ name: String,
            document: Document,
            serviceAccount: ServiceAccount,
            backends: [CloudRunService] = [],
            location: Region? = nil,
            displayName: String? = nil,
            options: Resource.Options? = nil,
            context: Context = .current
        ) {
            for backend in backends {
                // API Gateway reaches backends over their public run.app URL.
                precondition(
                    backend.ingress == .all,
                    "API Gateway backends must allow all ingress; internal ingress rejects gateway requests"
                )
            }
            self.serviceAccount = serviceAccount
            let projectID = GCP.projectID(options: options, context: context)
            let apiID = tokenize(context.gcpStage, name, maxLength: 63)

            api = Resource(
                name: "\(name)-api",
                type: "gcp:apigateway:Api",
                properties: [
                    "project": projectID,
                    "apiId": apiID,
                    "displayName": displayName,
                ],
                options: options,
                context: context
            )

            // API Gateway's own service agent already has the token-minting
            // permission it needs through roles/apigateway.serviceAgent. The
            // deploying identity needs roles/iam.serviceAccountUser on
            // `serviceAccount` to attach it to the configuration.
            for backend in backends {
                backend.allowInvocation(from: serviceAccount)
            }

            configuration = Resource(
                name: "\(name)-configuration",
                type: "gcp:apigateway:ApiConfig",
                properties: [
                    "project": projectID,
                    "api": api.output.keyPath("apiId"),
                    // Pulumi resolves document and identity outputs before deciding
                    // whether to replace this immutable config. Let the provider
                    // generate a fresh ID for every replacement, including changes
                    // that leave the Swift interpolation tokens unchanged.
                    "apiConfigIdPrefix": tokenize(
                        apiID,
                        "config",
                        maxLength: 36
                    ) + "-",
                    "displayName": displayName,
                    "gatewayConfig": [
                        "backendConfig": [
                            "googleServiceAccount": serviceAccount.email
                        ]
                    ],
                    "openapiDocuments": document.openapiDocuments(context: context),
                    "grpcServices": document.grpcServices,
                    "managedServiceConfigs": document.managedServiceConfigurations(context: context),
                ],
                options: options,
                context: context,
                dependsOn: [api]
            )

            gateway = Resource(
                name: name,
                type: "gcp:apigateway:Gateway",
                properties: [
                    "project": projectID,
                    "region": GCP.resolvedRegion(location, options: options, context: context).rawValue,
                    // Gateway IDs are limited to 49 characters, unlike API IDs.
                    "gatewayId": tokenize(context.gcpStage, name, maxLength: 49),
                    "displayName": displayName,
                    "apiConfig": configuration.id,
                ],
                options: options,
                context: context,
                dependsOn: [configuration]
            )
        }
    }
}

extension GCP.APIGateway {
    /// API configuration contents are base64 encoded for the API Gateway API.
    public enum Document: Sendable {
        case grpc(
            fileDescriptorSet: Data,
            descriptorPath: String = "api_descriptor.pb",
            serviceConfiguration: String,
            configurationPath: String = "api_config.yaml"
        )
        case openAPI(contents: String, path: String = "openapi.yaml")

        fileprivate func openapiDocuments(context: Context) -> AnyEncodable? {
            switch self {
            case .grpc:
                nil
            case .openAPI(let contents, let path):
                [
                    [
                        "document": [
                            "path": path,
                            "contents": ["fn::toBase64": GCP.literal(contents, context: context)],
                        ]
                    ]
                ]
            }
        }

        fileprivate var grpcServices: AnyEncodable? {
            switch self {
            case .grpc(let fileDescriptorSet, let descriptorPath, _, _):
                [
                    [
                        "fileDescriptorSet": [
                            "path": descriptorPath,
                            "contents": fileDescriptorSet.base64EncodedString(),
                        ]
                    ]
                ]
            case .openAPI:
                nil
            }
        }

        fileprivate func managedServiceConfigurations(context: Context) -> AnyEncodable? {
            switch self {
            case .grpc(_, _, let serviceConfiguration, let configurationPath):
                [
                    [
                        "path": configurationPath,
                        "contents": ["fn::toBase64": GCP.literal(serviceConfiguration, context: context)],
                    ]
                ]
            case .openAPI:
                nil
            }
        }
    }
}
