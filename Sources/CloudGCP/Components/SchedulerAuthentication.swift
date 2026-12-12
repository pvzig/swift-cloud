import CloudCore

enum SchedulerAuthentication {
    case oidc(GCP.ServiceAccount, audience: (any Input<String>)?)
    case oauth(GCP.ServiceAccount, scope: String)

    func addToken(to target: inout [String: AnyEncodable]) {
        switch self {
        case .oidc(let account, let audience):
            target["oidcToken"] = ["serviceAccountEmail": account.email, "audience": AnyEncodable(audience)]
        case .oauth(let account, let scope):
            target["oauthToken"] = ["serviceAccountEmail": account.email, "scope": scope]
        }
    }
}
