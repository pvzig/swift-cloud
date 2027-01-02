import Testing

@testable import CloudAWS
@testable import CloudCore

struct SharedResourceTests {
    @Test func twoImageFunctionsShareInfrastructureAndRepeatedGrants() {
        let context = makeContext()
        let topic = AWS.Topic("events", context: context)
        for name in ["reader", "writer"] {
            let function = AWS.Function(
                name, targetName: "Worker", vpc: .private(.default(context: context)),
                packageType: .image, context: context
            )
            topic.subscribe(function).subscribe(function)
            function.link(topic)
        }
        let counts = Dictionary(grouping: context.store.resources, by: \.type).mapValues(\.count)
        #expect(counts["aws:lambda:Function"] == 2)
        #expect(counts["awsx:ecr:Image"] == 2)
        #expect(counts["aws:ecr:Repository"] == 1)
        #expect(counts["aws:ecr:LifecyclePolicy"] == 1)
        #expect(counts["awsx:ec2:DefaultVpc"] == 1)
        #expect(counts["aws:ec2:DefaultSecurityGroup"] == 1)
        #expect(counts["aws:iam:RolePolicy"] == 2)
        #expect(counts["aws:sns:TopicSubscription"] == 2)
        #expect(counts["aws:lambda:Permission"] == 2)
    }

    @Test func sameNameLinksWithDifferentPoliciesAreRejected() async {
        await #expect(processExitsWith: .failure) {
            let function = AWS.Function("reader", targetName: "Worker", context: makeContext())
            function.link(Link("documents", actions: ["s3:GetObject"]))
            function.link(Link("documents", actions: ["s3:PutObject"]))
        }
    }
}
