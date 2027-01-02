extension AWS {
    public enum Cloudfront {
        public struct GetOriginRequestPolicy {
            public let id: String
            public let etag: String
            public let name: String
        }

        public static func getOriginRequestPolicy(
            name: String, provider: (any ResourceProvider)? = nil, context: Context = .current
        ) -> Output<GetOriginRequestPolicy> {
            let scope = provider.map { "-\($0.resource.chosenName)" } ?? ""
            let variable = Variable<GetOriginRequestPolicy>.invoke(
                name: "\(name)\(scope)-origin-request-policy",
                function: "aws:cloudfront:getOriginRequestPolicy",
                arguments: ["name": name], provider: provider, context: context
            )
            return variable.output
        }
    }
}
