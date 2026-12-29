import Testing

@testable import CloudCore
@testable import CloudGCP

@Suite("GCP Cloud Run workloads")
struct CloudRunWorkloadTests {
    @Test("Cloud Run jobs support execution, scheduling, secrets, VPC access, and links")
    func job() throws {
        let context = makeContext()
        let identity = GCP.ServiceAccount("job-runner", context: context)
        let schedulerIdentity = GCP.ServiceAccount("job-scheduler", context: context)
        let vpc = GCP.VPC("main", context: context)
        let bucket = GCP.Bucket("results", context: context)
        let job = GCP.CloudRunJob(
            "processor",
            image: "us-docker.pkg.dev/example/processor:latest",
            serviceAccount: identity,
            taskCount: 8,
            parallelism: 4,
            timeout: .seconds(900) + .milliseconds(500),
            environment: ["mode": "batch"],
            secretEnvironment: [.init("api-key", secret: "api-key")],
            command: ["./processor"],
            arguments: ["--once"],
            vpc: vpc,
            context: context
        ).link(bucket)
        let schedule = GCP.SchedulerJob(
            "processor-nightly",
            schedule: "0 2 * * *",
            target: .cloudRunJob(job, serviceAccount: schedulerIdentity),
            context: context
        )

        let jobProperties = try properties(type: "gcp:cloudrunv2:Job", in: context)
        let execution = try #require(jobProperties["template"] as? [String: Any])
        #expect(execution["taskCount"] as? Int == 8)
        #expect(execution["parallelism"] as? Int == 4)
        let template = try #require(execution["template"] as? [String: Any])
        #expect(template["serviceAccount"] as? String == "${testing-job-runner-service-account.email}")
        #expect(template["timeout"] as? String == "900.500s")
        let containers = try #require(template["containers"] as? [[String: Any]])
        let container = try #require(containers.first)
        #expect(container["commands"] as? [String] == ["./processor"])
        #expect(container["args"] as? [String] == ["--once"])
        let environment = try #require(container["envs"] as? [[String: Any]])
        #expect(environment.contains { $0["name"] as? String == "MODE" })
        #expect(environment.contains { $0["name"] as? String == "API_KEY" && $0["valueSource"] != nil })

        let scheduler = try properties(type: "gcp:cloudscheduler:Job", in: context)
        let target = try #require(scheduler["httpTarget"] as? [String: Any])
        #expect(
            target["uri"] as? String
                == "https://run.googleapis.com/v2/projects/example-project/locations/${testing-processor.location}/jobs/${testing-processor.name}:run"
        )
        let token = try #require(target["oauthToken"] as? [String: Any])
        #expect(token["serviceAccountEmail"] as? String == "${testing-job-scheduler-service-account.email}")
        let grant = try resource(type: "gcp:cloudrunv2:JobIamMember", in: context)
        #expect(schedule.job.dependsOn?.contains { $0.resource.chosenName == grant.chosenName } == true)
        #expect(context.store.resources.contains { $0.type == "gcp:storage:BucketIAMMember" })
        #expect(job.environment.values.keys.contains("BUCKET_RESULTS_NAME"))
    }

    @Test("Cloud Run worker pools support scaling to zero and linked resources")
    func workerPool() throws {
        let context = makeContext()
        let identity = GCP.ServiceAccount("worker-identity", context: context)
        let bucket = GCP.Bucket("work-items", context: context)
        let worker = GCP.CloudRunWorkerPool(
            "consumer",
            image: "us-docker.pkg.dev/example/consumer:latest",
            serviceAccount: identity,
            scaling: .manual(instanceCount: 0),
            environment: ["subscription": "jobs"],
            context: context
        ).link(bucket)

        let properties = try properties(type: "gcp:cloudrunv2:WorkerPool", in: context)
        let scaling = try #require(properties["scaling"] as? [String: Any])
        #expect(scaling["scalingMode"] as? String == "MANUAL")
        #expect(scaling["manualInstanceCount"] as? Int == 0)
        #expect(scaling["minInstanceCount"] == nil)
        #expect(scaling["maxInstanceCount"] == nil)
        #expect(properties["launchStage"] as? String == nil)
        let plugins = context.store.pluginsToInstall(for: context.project.providers)
        #expect(plugins.filter { $0.name == "gcp" } == [.gcp])
        #expect(worker.workerPool.pulumiDefinition.options?.version == nil)
        let template = try #require(properties["template"] as? [String: Any])
        #expect(template["serviceAccount"] as? String == "${testing-worker-identity-service-account.email}")
        #expect(worker.environment.values.keys.contains("BUCKET_WORK_ITEMS_NAME"))
    }

    @Test("Automatic workers share a published GCP plugin and only send automatic scaling fields")
    func automaticWorkers() throws {
        let context = makeContext()
        let first = GCP.CloudRunWorkerPool(
            "first", image: "test", scaling: .automatic(maximumInstances: 3), context: context)
        let second = GCP.CloudRunWorkerPool(
            "second", image: "test", scaling: .automatic(minimumInstances: 2, maximumInstances: 5), context: context)
        for (worker, minimum, maximum) in [(first, 1, 3), (second, 2, 5)] {
            let workerProperties = try properties(of: worker.workerPool)
            #expect(workerProperties["launchStage"] as? String == "BETA")
            let scaling = try #require(workerProperties["scaling"] as? [String: Any])
            #expect(scaling["scalingMode"] as? String == "AUTOMATIC")
            #expect(scaling["minInstanceCount"] as? Int == minimum)
            #expect(scaling["maxInstanceCount"] as? Int == maximum)
            #expect(scaling["manualInstanceCount"] == nil)
            #expect(worker.workerPool.pulumiDefinition.options?.version == "8.39.0")
        }
        let plugins = context.store.pluginsToInstall(for: context.project.providers)
        #expect(plugins.filter { $0.name == "gcp" } == [.gcp, .gcpAutomaticWorker])
        #expect(Pulumi.Plugin.gcpAutomaticWorker.repo == Pulumi.Plugin.gcp.repo)
        #expect(context.store.preparations.isEmpty)
        #expect(context.store.builds.isEmpty)
    }

    @Test("The worker plugin never becomes the default for other resources or earlier lookups")
    func mixedWorkerPlugins() throws {
        let context = makeContext()
        _ = GCP.getProject(context: context)
        let manual = GCP.CloudRunWorkerPool(
            "paused", image: "test", scaling: .manual(instanceCount: 0), context: context)
        let automatic = GCP.CloudRunWorkerPool(
            "automatic", image: "test", scaling: .automatic(maximumInstances: 2), context: context)
        let bucket = GCP.Bucket("events", context: context)
        let random = Random.Bytes("nonce", length: 16, context: context)
        let resources = context.store.pulumiResources()
        #expect(resources[automatic.workerPool.internalName]?.options?.version == "8.39.0")
        #expect(resources[manual.workerPool.internalName]?.options?.version == Pulumi.Plugin.gcp.version)
        #expect(resources[bucket.bucket.internalName]?.options?.version == Pulumi.Plugin.gcp.version)
        #expect(resources[random.resource.internalName]?.options?.version == nil)
        let lookup = try #require(variableDefinitions(in: context).values.first as? [String: Any])
        let invoke = try #require(lookup["fn::invoke"] as? [String: Any])
        let options = try #require(invoke["options"] as? [String: String])
        #expect(options["version"] == Pulumi.Plugin.gcp.version)
    }

    @Test("An explicit provider keeps its project, region and zone when workers use different plugin versions")
    func workerProviders() throws {
        let context = makeContext()
        let provider = GCP.Provider(
            "west", projectID: "other", region: .usWest1, zone: "us-west1-b", context: context)
        let identity = GCP.ServiceAccount("worker", options: .provider(provider), context: context)
        let manual = GCP.CloudRunWorkerPool(
            "paused", image: "test", scaling: .manual(instanceCount: 0), options: .provider(provider), context: context)
        let workers = ["one", "two"].map {
            GCP.CloudRunWorkerPool(
                $0, image: "test", scaling: .automatic(maximumInstances: 2),
                options: .provider(provider).protect(), context: context)
        }
        context.store.addDependencies([identity], to: workers[0].workerPool)
        let providers = context.store.resources.filter { $0.type == "pulumi:providers:gcp" }
        #expect(providers.count == 2)
        #expect(context.store.pluginsToInstall(for: []) == [.gcp, .gcpAutomaticWorker])
        let alternate = try #require(providers.first { $0.internalName != provider.resource.internalName })
        let config = try properties(of: alternate)
        #expect(config["project"] as? String == "other")
        #expect(config["region"] as? String == "us-west1")
        #expect(config["zone"] as? String == "us-west1-b")
        #expect(alternate.pulumiDefinition.options?.version == "8.39.0")
        #expect(provider.resource.pulumiDefinition.options?.version == Pulumi.Plugin.gcp.version)
        #expect(manual.workerPool.pulumiDefinition.options?.provider?.description == provider.output.description)
        for worker in workers {
            let fields = try properties(of: worker.workerPool)
            #expect(fields["project"] as? String == "other")
            #expect(fields["location"] as? String == "us-west1")
            let options = try #require(worker.workerPool.pulumiDefinition.options)
            #expect(options.provider?.description == alternate.output.description)
            #expect(options.protect == true)
        }
        #expect(
            workers[0].workerPool.pulumiDefinition.options?.dependsOn?.first?.description == identity.output.description
        )
    }

    @Test("Automatic worker pools require a positive, ordered range")
    func invalidWorkerScaling() async {
        await #expect(processExitsWith: .failure) {
            _ = GCP.CloudRunWorkerPool(
                "worker", image: "test", scaling: .automatic(minimumInstances: 0, maximumInstances: 1),
                context: makeContext())
        }
        await #expect(processExitsWith: .failure) {
            _ = GCP.CloudRunWorkerPool(
                "worker", image: "test", scaling: .automatic(minimumInstances: 2, maximumInstances: 1),
                context: makeContext())
        }
    }

    @Test("Jobs and worker pools require 512 MiB for always-allocated CPU")
    func alwaysAllocatedMemory() async {
        await #expect(processExitsWith: .failure) {
            _ = GCP.CloudRunJob("job", image: "test", memory: "256Mi", context: makeContext())
        }
        await #expect(processExitsWith: .failure) {
            _ = GCP.CloudRunWorkerPool("worker", image: "test", memory: "256Mi", context: makeContext())
        }
    }

    @Test("Cloud Run jobs reject duplicate normalized secret names")
    func duplicateJobSecretEnvironmentNames() async {
        await #expect(processExitsWith: .failure) {
            _ = GCP.CloudRunJob(
                "processor",
                image: "us-docker.pkg.dev/example/processor:latest",
                secretEnvironment: [
                    .init("api-key", secret: "first"),
                    .init("API_KEY", secret: "second"),
                ],
                context: makeContext()
            )
        }
    }

    @Test("Cloud Run worker pools reject duplicate normalized secret names")
    func duplicateWorkerPoolSecretEnvironmentNames() async {
        await #expect(processExitsWith: .failure) {
            _ = GCP.CloudRunWorkerPool(
                "consumer",
                image: "us-docker.pkg.dev/example/consumer:latest",
                secretEnvironment: [
                    .init("api-key", secret: "first"),
                    .init("API_KEY", secret: "second"),
                ],
                context: makeContext()
            )
        }
    }

    @Test("Cloud Run sidecars reject duplicate normalized secret names")
    func duplicateSidecarSecretEnvironmentNames() async {
        await #expect(processExitsWith: .failure) {
            _ = GCP.CloudRunService.Sidecar(
                "collector",
                image: "us-docker.pkg.dev/example/collector:latest",
                secretEnvironment: [
                    .init("api-key", secret: "first"),
                    .init("API_KEY", secret: "second"),
                ]
            )
        }
    }
}
