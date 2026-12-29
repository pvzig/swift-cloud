import CloudCore

extension GCP {
    public struct SchedulerJob: GCPComponent {
        public let job: Resource

        public var name: Output<String> {
            job.name
        }

        /// - Parameter attemptDeadline: How long Cloud Scheduler waits for an HTTP
        ///   target to respond. Defaults to 180 seconds. Pub/Sub targets have no
        ///   deadline, so it must be omitted for them.
        public init(
            _ name: String,
            schedule: String,
            target: Target,
            location: Region? = nil,
            timeZone: String = "Etc/UTC",
            paused: Bool = false,
            attemptDeadline: Duration? = nil,
            retry: Retry = .init(),
            options: Resource.Options? = nil,
            context: Context = .current
        ) {
            var properties = target.properties(attemptDeadline: attemptDeadline, context: context)
            properties["project"] = AnyEncodable(GCP.projectID(options: options, context: context))
            properties["region"] = AnyEncodable(
                GCP.resolvedRegion(location, options: options, context: context).rawValue)
            properties["name"] = AnyEncodable(tokenize(context.gcpStage, name, maxLength: 500))
            properties["schedule"] = AnyEncodable(schedule)
            properties["timeZone"] = AnyEncodable(timeZone)
            properties["paused"] = AnyEncodable(paused)
            properties["retryConfig"] = retry.properties
            job = Resource(
                name: name,
                type: "gcp:cloudscheduler:Job",
                properties: AnyEncodable(properties),
                options: options,
                context: context,
                dependsOn: target.invocationGrant.map { [$0] }
            )
        }
    }
}

extension GCP.SchedulerJob {
    public enum HTTPMethod: String, Sendable {
        case delete = "DELETE"
        case get = "GET"
        case patch = "PATCH"
        case post = "POST"
        case put = "PUT"
    }

    public enum Target: Sendable {
        case http(
            uri: any Input<String>,
            method: HTTPMethod,
            serviceAccount: GCP.ServiceAccount?,
            audience: (any Input<String>)?,
            headers: [String: String],
            bodyBase64: String?
        )
        case oauthHTTP(
            uri: any Input<String>,
            method: HTTPMethod,
            serviceAccount: GCP.ServiceAccount,
            scope: String,
            headers: [String: String],
            bodyBase64: String?
        )
        case pubSub(topic: GCP.Topic, dataBase64: String?, attributes: [String: String])
        /// Calls a Cloud Run service with an OIDC token for `serviceAccount`.
        case cloudRun(
            GCP.CloudRunService,
            path: String = "",
            method: HTTPMethod = .post,
            serviceAccount: GCP.ServiceAccount,
            headers: [String: String] = [:],
            bodyBase64: String? = nil
        )
        /// Executes a Cloud Run job. A body with execution overrides requires a
        /// stronger role, which is granted automatically.
        case cloudRunJob(
            GCP.CloudRunJob,
            serviceAccount: GCP.ServiceAccount,
            bodyBase64: String? = nil
        )

        fileprivate func properties(attemptDeadline: Duration?, context: Context) -> [String: AnyEncodable] {
            func http(
                uri: any Input<String>,
                method: HTTPMethod,
                headers: [String: String],
                body: String?,
                authentication: SchedulerAuthentication?
            ) -> [String: AnyEncodable] {
                let deadline = attemptDeadline ?? .seconds(180)
                precondition(
                    (.seconds(15)...Duration.seconds(1_800)).contains(deadline),
                    "attemptDeadline must be between 15 and 1800 seconds"
                )
                precondition(
                    body == nil || [.patch, .post, .put].contains(method),
                    "HTTP bodies require PATCH, POST, or PUT"
                )
                var target: [String: AnyEncodable] = [
                    "uri": AnyEncodable(uri),
                    "httpMethod": AnyEncodable(method.rawValue),
                    "headers": AnyEncodable(headers.mapValues { GCP.literal($0, context: context) as String }),
                    "body": AnyEncodable(body),
                ]
                authentication?.addToken(to: &target)
                return ["httpTarget": AnyEncodable(target), "attemptDeadline": AnyEncodable(deadline.protobufString)]
            }

            switch self {
            case .http(let uri, let method, let serviceAccount, let audience, let headers, let body):
                precondition(serviceAccount != nil || audience == nil, "an OIDC audience requires a service account")
                return http(
                    uri: uri, method: method, headers: headers, body: body,
                    authentication: serviceAccount.map { .oidc($0, audience: audience) })
            case .oauthHTTP(let uri, let method, let serviceAccount, let scope, let headers, let body):
                return http(
                    uri: uri, method: method, headers: headers, body: body,
                    authentication: .oauth(serviceAccount, scope: scope))
            case .cloudRun(let service, let path, let method, let serviceAccount, let headers, let body):
                return http(
                    uri: "\(service.url)\(service.requestPath(path))", method: method, headers: headers, body: body,
                    authentication: .oidc(serviceAccount, audience: service.url)
                )
            case .cloudRunJob(let job, let serviceAccount, let body):
                return http(
                    uri: job.runURI, method: .post, headers: ["Content-Type": "application/json"], body: body,
                    authentication: .oauth(serviceAccount, scope: "https://www.googleapis.com/auth/cloud-platform")
                )
            case .pubSub(let topic, let data, let attributes):
                precondition(attemptDeadline == nil, "attemptDeadline applies only to HTTP targets")
                precondition(
                    data?.isEmpty == false || attributes.isEmpty == false,
                    "a Pub/Sub target requires data or at least one attribute"
                )
                return [
                    "pubsubTarget": [
                        "topicName": topic.id,
                        "data": data,
                        "attributes": attributes.mapValues { GCP.literal($0, context: context) as String },
                    ]
                ]
            }
        }

        /// Authorizes the scheduler identity against the destination it will call.
        ///
        /// This runs when the job is declared rather than when the target value is
        /// constructed, so building a target that is never scheduled does not leave
        /// an orphan IAM binding in the stack.
        fileprivate var invocationGrant: Resource? {
            switch self {
            case .cloudRun(let service, _, _, let serviceAccount, _, _):
                service.invocationGrant(to: serviceAccount)
            case .cloudRunJob(let job, let serviceAccount, let body):
                // Any request body carries execution overrides.
                job.executionGrant(to: serviceAccount, withOverrides: body != nil)
            case .http, .oauthHTTP, .pubSub:
                nil
            }
        }
    }

    public struct Retry: Sendable {
        public let retryCount: Int
        public let minimumBackoff: Duration
        public let maximumBackoff: Duration
        public let maximumDoublings: Int

        public init(
            retryCount: Int = 3,
            minimumBackoff: Duration = .seconds(5),
            maximumBackoff: Duration = .seconds(3600),
            maximumDoublings: Int = 5
        ) {
            precondition((0...5).contains(retryCount), "retryCount must be between 0 and 5")
            precondition(minimumBackoff >= .zero, "minimumBackoff must not be negative")
            precondition(maximumBackoff >= minimumBackoff, "maximumBackoff must not precede minimumBackoff")
            precondition(maximumDoublings >= 0, "maximumDoublings must not be negative")
            self.retryCount = retryCount
            self.minimumBackoff = minimumBackoff
            self.maximumBackoff = maximumBackoff
            self.maximumDoublings = maximumDoublings
        }

        fileprivate var properties: AnyEncodable {
            [
                "retryCount": retryCount,
                "minBackoffDuration": minimumBackoff.protobufString,
                "maxBackoffDuration": maximumBackoff.protobufString,
                "maxDoublings": maximumDoublings,
            ]
        }
    }
}
