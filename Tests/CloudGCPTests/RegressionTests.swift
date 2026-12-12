import Foundation
import Testing

@testable import CloudCore
@testable import CloudGCP

/// Behavior that previously generated projects Google Cloud or Pulumi rejected.
@Suite("GCP deployment regressions")
struct RegressionTests {
    @Test("Components of different types cannot share a logical name")
    func logicalNameCollision() async {
        await #expect(processExitsWith: .failure) {
            let context = makeContext()
            let vpc = GCP.VPC("main", context: context)
            _ = GCP.SQLDatabase("main", vpc: vpc, context: context)
        }
    }

    @Test("Subscriptions reference their topic by its fully qualified ID")
    func subscriptionTopicID() throws {
        let context = makeContext()
        let shared = GCP.Provider("shared", projectID: "shared-project", context: context)
        let topic = GCP.Topic("events", options: .provider(shared), context: context)
        _ = GCP.Subscription("events-worker", topic: topic, context: context)

        let subscription = try properties(type: "gcp:pubsub:Subscription", in: context)
        #expect(subscription["topic"] as? String == "${testing-events.id}")
        #expect(subscription["project"] as? String == "example-project")
    }

    @Test("CNAME records point at fully qualified hostnames")
    func cnameTrailingDot() throws {
        let context = makeContext()
        let dns = GCP.DNS("example-zone", zoneName: "example.com", context: context)
        _ = dns.createAlias(name: "www.example.com", target: "ghs.googlehosted.com", ttl: .seconds(60))
        _ = dns.createAlias(name: "docs.example.com", target: "docs.example.net.", ttl: .seconds(60))

        let records = try context.store.resources
            .filter { $0.type == "gcp:dns:RecordSet" }
            .map { try properties(of: $0)["rrdatas"] as? [String] }
        #expect(records.contains { $0 == ["ghs.googlehosted.com."] })
        #expect(records.contains { $0 == ["docs.example.net."] })
    }

    @Test("CNAME targets known only at deployment are normalized to one trailing dot")
    func dynamicCNAMETarget() throws {
        let context = makeContext()
        let dns = GCP.DNS("example-zone", zoneName: "example.com", context: context)
        let gateway = GCP.APIGateway(
            "public-api",
            document: .openAPI(contents: "openapi: 3.0.0"),
            serviceAccount: GCP.ServiceAccount("gateway", context: context),
            context: context
        )
        _ = dns.createAlias(name: "api.example.com", target: gateway.hostname, ttl: .seconds(60))

        let record = try properties(type: "gcp:dns:RecordSet", in: context)
        let rrdatas = try #require(record["rrdatas"] as? [String])
        #expect(rrdatas.count == 1)
        #expect(rrdatas[0].hasSuffix(".result}."))
    }

    @Test("GCP DNS works from a non-GCP project when given a provider")
    func crossCloudDNS() throws {
        struct OtherProject: Project {
            func build() async throws -> Outputs { [:] }
        }
        let context = Context(
            stage: "testing",
            project: OtherProject(),
            package: .init(name: "test"),
            store: .init(),
            builder: .init()
        )
        let provider = GCP.Provider("dns", projectID: "dns-project", context: context)
        let dns = GCP.DNS("example-zone", zoneName: "example.com", options: .provider(provider), context: context)
        _ = dns.createRecord(type: .a, name: "www.example.com", target: "203.0.113.10", ttl: .seconds(60))

        let record = try properties(type: "gcp:dns:RecordSet", in: context)
        #expect(record["project"] as? String == "dns-project")
    }

    @Test("Gateway IDs fit API Gateway's 49-character limit")
    func gatewayIDLength() throws {
        let context = makeContext(stage: "feature-very-long-branch-name-for-testing")
        let name = "customer-facing-public-api-with-a-long-name"
        _ = GCP.APIGateway(
            name,
            document: .openAPI(contents: "openapi: 3.0.0"),
            serviceAccount: GCP.ServiceAccount("gateway", context: context),
            context: context
        )

        let api = try properties(type: "gcp:apigateway:Api", in: context)
        let gateway = try properties(type: "gcp:apigateway:Gateway", in: context)
        #expect(try #require(api["apiId"] as? String).count <= 63)
        #expect(try #require(gateway["gatewayId"] as? String).count <= 49)
    }

    @Test("API Gateway rejects backends that only accept internal traffic")
    func gatewayInternalBackend() async {
        await #expect(processExitsWith: .failure) {
            let context = makeContext()
            let service = GCP.CloudRunService(
                "api",
                image: "us-docker.pkg.dev/example/api:latest",
                ingress: .internalLoadBalancer,
                context: context
            )
            _ = GCP.APIGateway(
                "public-api",
                document: .openAPI(contents: "openapi: 3.0.0"),
                serviceAccount: GCP.ServiceAccount("gateway", context: context),
                backends: [service],
                context: context
            )
        }
    }

    @Test(
        "Cloud Run accepts every memory quantity format the platform accepts",
        arguments: ["512Mi", "1Gi", "0.5Gi", "1G", "512M", "262144Ki", "1.5Gi"]
    )
    func memoryQuantities(memory: String) {
        GCP.CloudRunService.validateResourceLimits(cpu: 1, memory: memory)
        #expect(GCP.CloudRunService.memoryMiB(memory) != nil)
    }

    @Test("Cloud Run memory quantities convert to mebibytes")
    func memoryConversion() {
        #expect(GCP.CloudRunService.memoryMiB("1Gi") == 1_024)
        #expect(GCP.CloudRunService.memoryMiB("0.5Gi") == 512)
        #expect(GCP.CloudRunService.memoryMiB("2048Ki") == 2)
        #expect(GCP.CloudRunService.memoryMiB("1G") == 1e9 / 1_048_576)
        #expect(GCP.CloudRunService.memoryMiB("lots") == nil)
        #expect(GCP.CloudRunService.memoryMiB("-1Gi") == nil)
        // Two CPUs need no more memory than one.
        GCP.CloudRunService.validateResourceLimits(cpu: 2, memory: "256Mi")
    }

    @Test("Cloud Run rejects memory without a unit")
    func memoryWithoutUnit() async {
        await #expect(processExitsWith: .failure) {
            GCP.CloudRunService.validateResourceLimits(cpu: 1, memory: "512")
        }
    }

    @Test("Scheduled job runs with overrides get the role that allows overrides")
    func jobOverridesRole() throws {
        let context = makeContext()
        let scheduler = GCP.ServiceAccount("scheduler", context: context)
        let job = GCP.CloudRunJob("batch", image: "us-docker.pkg.dev/example/batch:latest", context: context)
        _ = GCP.SchedulerJob(
            "plain",
            schedule: "0 * * * *",
            target: .cloudRunJob(job, serviceAccount: scheduler),
            context: context
        )
        _ = GCP.SchedulerJob(
            "overridden",
            schedule: "30 * * * *",
            target: .cloudRunJob(job, serviceAccount: scheduler, bodyBase64: "eyJvdmVycmlkZXMiOnt9fQ=="),
            context: context
        )

        let roles = try context.store.resources
            .filter { $0.type == "gcp:cloudrunv2:JobIamMember" }
            .map { try properties(of: $0)["role"] as? String }
        #expect(Set(roles) == ["roles/run.invoker", "roles/run.jobsExecutorWithOverrides"])
    }

    @Test("Pub/Sub scheduler targets omit the HTTP attempt deadline")
    func pubSubAttemptDeadline() throws {
        let context = makeContext()
        let topic = GCP.Topic("ticks", context: context)
        _ = GCP.SchedulerJob(
            "tick",
            schedule: "* * * * *",
            target: .pubSub(topic: topic, dataBase64: "dGljaw==", attributes: [:]),
            context: context
        )
        let job = try properties(type: "gcp:cloudscheduler:Job", in: context)
        #expect(job["attemptDeadline"] as? String == nil)
        let pubsubTarget = try #require(job["pubsubTarget"] as? [String: Any])
        #expect(pubsubTarget["topicName"] as? String == "${testing-ticks.id}")
    }

    @Test("Pub/Sub scheduler targets reject an attempt deadline")
    func pubSubAttemptDeadlineRejected() async {
        await #expect(processExitsWith: .failure) {
            let context = makeContext()
            _ = GCP.SchedulerJob(
                "tick",
                schedule: "* * * * *",
                target: .pubSub(topic: GCP.Topic("ticks", context: context), dataBase64: "dGljaw==", attributes: [:]),
                attemptDeadline: .seconds(60),
                context: context
            )
        }
    }

    @Test("Cloud Run workloads with a VPC run in the VPC's region")
    func vpcRegion() throws {
        let context = makeContext()
        let vpc = GCP.VPC("network", location: .europeWest1, context: context)
        _ = GCP.CloudRunService("api", image: "us-docker.pkg.dev/example/api:latest", vpc: vpc, context: context)
        _ = GCP.CloudRunJob("batch", image: "us-docker.pkg.dev/example/batch:latest", vpc: vpc, context: context)
        _ = GCP.CloudRunWorkerPool("worker", image: "us-docker.pkg.dev/example/worker:latest", vpc: vpc, context: context)

        for type in ["gcp:cloudrunv2:Service", "gcp:cloudrunv2:Job", "gcp:cloudrunv2:WorkerPool"] {
            #expect(try properties(type: type, in: context)["location"] as? String == "europe-west1")
        }
    }

    @Test("Cloud Run rejects a region that differs from its VPC")
    func vpcRegionMismatch() async {
        await #expect(processExitsWith: .failure) {
            let context = makeContext()
            let vpc = GCP.VPC("network", location: .europeWest1, context: context)
            _ = GCP.CloudRunService(
                "api",
                image: "us-docker.pkg.dev/example/api:latest",
                location: .usEast1,
                vpc: vpc,
                context: context
            )
        }
    }

    @Test("Derived IAM grants do not inherit protection")
    func grantsAreNotProtected() throws {
        let context = makeContext()
        let identity = GCP.ServiceAccount("backend", context: context)
        let service = GCP.CloudRunService(
            "api",
            image: "us-docker.pkg.dev/example/api:latest",
            serviceAccount: identity,
            publicAccess: true,
            options: .protect(),
            context: context
        )
        let bucket = GCP.Bucket("assets", options: .protect(), context: context)
        service.link(bucket)

        let grants = context.store.resources.filter { $0.type.contains("IAMMember") || $0.type.contains("IamMember") }
        #expect(grants.count == 2)
        for grant in grants {
            #expect(grant.pulumiProjectResources().values.first?.options?.protect == nil)
        }
        #expect(service.service.pulumiProjectResources().values.first?.options?.protect == true)
    }

    @Test("Literal dollar signs reach the container verbatim while output references resolve")
    func literalDollarSigns() throws {
        let context = makeContext()
        let bucket = GCP.Bucket("assets", context: context)
        _ = GCP.CloudRunJob(
            "batch",
            image: "us-docker.pkg.dev/example/batch:latest",
            environment: ["GREETING": "cost: $$5 for ${USER}", "BUCKET": bucket.name],
            command: ["/bin/sh", "-c"],
            arguments: ["echo ${HOME} and $$ to gs://\(bucket.name)"],
            context: context
        )

        let job = try properties(type: "gcp:cloudrunv2:Job", in: context)
        let outer = try #require(job["template"] as? [String: Any])
        let template = try #require(outer["template"] as? [String: Any])
        let containers = try #require(template["containers"] as? [[String: Any]])
        let container = try #require(containers.first)
        #expect(container["args"] as? [String] == ["echo $${HOME} and $$$$ to gs://${testing-assets.name}"])
        let envs = try #require(container["envs"] as? [[String: Any]])
        let values = Dictionary(uniqueKeysWithValues: envs.map { ($0["name"] as! String, $0["value"] as! String) })
        #expect(values["GREETING"] == "cost: $$$$5 for $${USER}")
        #expect(values["BUCKET"] == "${testing-assets.name}")
        // Job containers have no service-only fields such as liveness probes.
        #expect(container["livenessProbe"] == nil)
        #expect(container["ports"] == nil)
    }

    @Test("Environment keys that normalize to one name are rejected")
    func environmentKeyCollision() async {
        await #expect(processExitsWith: .failure) {
            _ = GCP.CloudRunService(
                "api",
                image: "us-docker.pkg.dev/example/api:latest",
                environment: ["api-key": "one", "API_KEY": "two"],
                context: makeContext()
            )
        }
    }

    @Test("Eventarc storage criteria can match a bucket's physical name")
    func eventarcBucketCriterion() throws {
        let context = makeContext()
        let bucket = GCP.Bucket("assets", context: context)
        let service = GCP.CloudRunService("worker", image: "us-docker.pkg.dev/example/worker:latest", context: context)
        _ = GCP.EventarcTrigger(
            "asset-created",
            eventType: "google.cloud.storage.object.v1.finalized",
            target: .cloudRun(service),
            serviceAccount: GCP.ServiceAccount("events", context: context),
            criteria: [.bucket(bucket)],
            context: context
        )

        let trigger = try properties(type: "gcp:eventarc:Trigger", in: context)
        let criteria = try #require(trigger["matchingCriterias"] as? [[String: Any]])
        #expect(criteria.contains { $0["attribute"] as? String == "bucket" && $0["value"] as? String == "${testing-assets.name}" })
    }

    @Test("Eventarc and Firestore grants land in the resource's project")
    func crossProjectProjectRoles() throws {
        let context = makeContext()
        let data = GCP.Provider("data", projectID: "data-project", context: context)
        let identity = GCP.ServiceAccount("backend", context: context)
        let service = GCP.CloudRunService(
            "api",
            image: "us-docker.pkg.dev/example/api:latest",
            serviceAccount: identity,
            context: context
        )
        service.link(GCP.FirestoreDatabase("orders", options: .provider(data), context: context))
        _ = GCP.EventarcTrigger(
            "orders-changed",
            eventType: "google.cloud.firestore.document.v1.written",
            target: .workflow("projects/data-project/locations/us-east1/workflows/orders"),
            serviceAccount: identity,
            options: .provider(data),
            context: context
        )

        let grants = try context.store.resources
            .filter { $0.type == "gcp:projects:IAMMember" }
            .map { try properties(of: $0) }
        #expect(grants.count == 3)
        #expect(grants.allSatisfy { $0["project"] as? String == "data-project" })
    }

    @Test("Removing a stage can delete its private-services connection, buckets, and queues")
    func teardownSettings() throws {
        let context = makeContext()
        _ = GCP.VPC("network", context: context)
        _ = GCP.Bucket("assets", context: context)
        _ = GCP.TaskQueue("jobs", context: context)

        let connection = try properties(type: "gcp:servicenetworking:Connection", in: context)
        #expect(connection["deletionPolicy"] as? String == "ABANDON")
        #expect(try properties(type: "gcp:storage:Bucket", in: context)["forceDestroy"] as? Bool == true)

        // Cloud Tasks reserves deleted names, so queues get a regenerated suffix.
        let queue = try properties(type: "gcp:cloudtasks:Queue", in: context)
        #expect(queue["name"] as? String == "testing-jobs-${testing-jobs-queue-name-suffix.hex}")
        let logging = try #require(queue["stackdriverLoggingConfig"] as? [String: Any])
        #expect(logging["samplingRatio"] as? Double == 0)

        let production = makeContext(stage: "production")
        _ = GCP.Bucket("assets", context: production)
        #expect(try properties(type: "gcp:storage:Bucket", in: production)["forceDestroy"] as? Bool == false)
    }

    @Test("Firewall logging is opt-in")
    func firewallLoggingDefault() throws {
        let context = makeContext()
        let vpc = GCP.VPC("network", context: context)
        _ = GCP.FirewallRule(
            "allow-health-checks",
            vpc: vpc,
            action: .allow([.tcp(["8080"])]),
            sourceRanges: ["35.191.0.0/16"],
            context: context
        )
        let firewall = try properties(type: "gcp:compute:Firewall", in: context)
        #expect(firewall["logConfig"] as? [String: Any] == nil)
    }
}
