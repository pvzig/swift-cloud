import Testing

@testable import CloudCore
@testable import CloudGCP

@Suite("GCP Scheduler")
struct SchedulerTests {
    @Test("HTTP targets preserve the request independently of authentication", arguments: [false, true])
    func httpTarget(usesOAuth: Bool) throws {
        let context = makeContext()
        let uri = "https://example.com/run"
        let headers = ["X-Template": "${VALUE}"]
        let target: GCP.SchedulerJob.Target
        if usesOAuth {
            let account = GCP.ServiceAccount("scheduler", context: context)
            target = .oauthHTTP(
                uri: uri, method: .post, serviceAccount: account, scope: "scope",
                headers: headers, bodyBase64: "e30="
            )
        } else {
            target = .http(
                uri: uri, method: .post, serviceAccount: nil, audience: nil,
                headers: headers, bodyBase64: "e30="
            )
        }
        let scheduler = GCP.SchedulerJob("report", schedule: "* * * * *", target: target, context: context)
        let job = try properties(of: scheduler.job)
        let http = try #require(job["httpTarget"] as? [String: Any])
        #expect(job["attemptDeadline"] as? String == "180s")
        #expect(http["uri"] as? String == uri)
        #expect(http["httpMethod"] as? String == "POST")
        #expect(http["headers"] as? [String: String] == ["X-Template": "$${VALUE}"])
        #expect(http["body"] as? String == "e30=")
        #expect(http["oidcToken"] == nil)
        if usesOAuth {
            let token = try #require(http["oauthToken"] as? [String: String])
            #expect(token["serviceAccountEmail"] == "${testing-scheduler-service-account.email}")
            #expect(token["scope"] == "scope")
        } else {
            #expect(http["oauthToken"] == nil)
        }
    }

    @Test("Scheduler invokes Cloud Run with an OIDC token and retry policy")
    func cloudRunTarget() throws {
        let context = makeContext()
        let schedulerIdentity = GCP.ServiceAccount("scheduler", context: context)
        let service = GCP.CloudRunService(
            "worker",
            image: "us-docker.pkg.dev/example/worker:latest",
            context: context
        )
        let schedule = GCP.SchedulerJob(
            "worker-tick",
            schedule: "*/5 * * * *",
            target: .cloudRun(
                service,
                path: "/internal/tick",
                serviceAccount: schedulerIdentity
            ),
            retry: .init(
                minimumBackoff: .milliseconds(500),
                maximumBackoff: .seconds(1) + .milliseconds(250)
            ),
            context: context
        )

        let job = try properties(type: "gcp:cloudscheduler:Job", in: context)
        #expect(job["schedule"] as? String == "*/5 * * * *")
        let target = try #require(job["httpTarget"] as? [String: Any])
        #expect(target["uri"] as? String == "${testing-worker.uri}/internal/tick")
        let token = try #require(target["oidcToken"] as? [String: Any])
        #expect(token["serviceAccountEmail"] as? String == "${testing-scheduler-service-account.email}")
        #expect(token["audience"] as? String == "${testing-worker.uri}")

        let retry = try #require(job["retryConfig"] as? [String: Any])
        #expect(retry["retryCount"] as? Int == 3)
        #expect(retry["minBackoffDuration"] as? String == "0.500s")
        #expect(retry["maxBackoffDuration"] as? String == "1.250s")
        let grant = try resource(type: "gcp:cloudrunv2:ServiceIamMember", in: context)
        #expect(schedule.job.dependsOn?.contains { $0.resource.chosenName == grant.chosenName } == true)
    }

    @Test("Cloud Run request paths cannot change the authenticated destination")
    func cloudRunRequestPath() throws {
        let context = makeContext()
        let identity = GCP.ServiceAccount("scheduler", context: context)
        let service = GCP.CloudRunService("worker", image: "test", context: context)
        let job = GCP.SchedulerJob(
            "worker-tick", schedule: "* * * * *",
            target: .cloudRun(service, path: "@example.com/run?mode=${MODE}", serviceAccount: identity),
            context: context
        )
        let properties = try properties(of: job.job)
        let target = try #require(properties["httpTarget"] as? [String: Any])
        #expect(target["uri"] as? String == "${testing-worker.uri}/@example.com/run?mode=$${MODE}")
    }

    @Test("Building a target does not grant access until a job schedules it")
    func targetsAreInert() throws {
        let context = makeContext()
        let schedulerIdentity = GCP.ServiceAccount("scheduler", context: context)
        let service = GCP.CloudRunService(
            "worker",
            image: "us-docker.pkg.dev/example/worker:latest",
            context: context
        )

        let target = GCP.SchedulerJob.Target.cloudRun(service, serviceAccount: schedulerIdentity)
        #expect(context.store.resources.contains { $0.type == "gcp:cloudrunv2:ServiceIamMember" } == false)

        _ = GCP.SchedulerJob(
            "worker-tick",
            schedule: "*/5 * * * *",
            target: target,
            context: context
        )
        #expect(context.store.resources.contains { $0.type == "gcp:cloudrunv2:ServiceIamMember" })
    }
}
