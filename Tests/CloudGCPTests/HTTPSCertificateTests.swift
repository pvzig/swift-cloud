import CloudCore
import Foundation
import Testing

@Suite("GCP managed HTTPS certificates")
struct HTTPSCertificateTests {
    private struct Rule: Decodable {
        let ipAddress: String
        let ipProtocol: String
        let portRange: String
        let target: String

        enum CodingKeys: String, CodingKey {
            case ipAddress = "IPAddress"
            case ipProtocol = "IPProtocol"
            case portRange, target
        }
    }

    private struct Proxy: Decodable {
        let sslCertificates: [String]
        let certificateMap: String?
    }

    private struct Certificate: Decodable {
        struct Managed: Decodable {
            let status: String
            let domains: [String]
            let domainStatus: [String: String]
        }

        let type: String
        let managed: Managed
        let certificate: String?
    }

    /// Read an existing deployment without creating resources or changing DNS.
    @Test(
        "The HTTPS frontend serves its Google-managed certificate over public DNS",
        .enabled(if: ProcessInfo.processInfo.environment["SWIFT_CLOUD_GCP_TEST_HTTPS_HOST"] != nil)
    )
    func liveHTTPSCertificate() async throws {
        let environment = ProcessInfo.processInfo.environment
        let project = try #require(environment["SWIFT_CLOUD_GCP_TEST_PROJECT"])
        let ruleName = try #require(environment["SWIFT_CLOUD_GCP_TEST_HTTPS_RULE"])
        let host = try #require(environment["SWIFT_CLOUD_GCP_TEST_HTTPS_HOST"]?.lowercased())
        try #require(!project.isEmpty)
        try #require(ruleName.wholeMatch(of: /[a-z][a-z0-9-]{0,62}/) != nil)

        func describe<T: Decodable>(_ kind: String, _ name: String) async throws -> T {
            let result = try await shellOut(
                to: .name("gcloud"),
                arguments: [
                    "compute", kind, "describe", name, "--global", "--project=\(project)", "--format=json", "--quiet",
                ],
                environment: environment
            )
            return try JSONDecoder().decode(T.self, from: Data(result.stdout.utf8))
        }

        let rule: Rule = try await describe("forwarding-rules", ruleName)
        try #require(rule.ipProtocol == "TCP" && ["443", "443-443"].contains(rule.portRange))
        try #require(rule.target.contains("/global/targetHttpsProxies/"))
        let proxy: Proxy = try await describe("target-https-proxies", (rule.target as NSString).lastPathComponent)
        try #require(proxy.certificateMap == nil && proxy.sslCertificates.count == 1)
        let reference = try #require(proxy.sslCertificates.first)
        try #require(reference.contains("/global/sslCertificates/"))
        let cert: Certificate = try await describe("ssl-certificates", (reference as NSString).lastPathComponent)
        try #require(cert.type == "MANAGED" && cert.managed.domains == [host])
        try #require(cert.managed.status == "ACTIVE", "Domain status: \(cert.managed.domainStatus)")
        try #require(cert.managed.domainStatus[host] == "ACTIVE")

        // Let curl resolve the hostname, send SNI and verify the trust chain.
        // Even a restricted backend can prove TLS without returning a 2xx.
        let probe = try await shellOut(
            to: .name("curl"),
            arguments: [
                "--disable", "--silent", "--show-error", "--noproxy", "*", "--max-time", "15", "--head",
                "--output", "/dev/null", "--write-out", "%{remote_ip}\\n%{certs}", "https://\(host)/",
            ],
            environment: environment
        )
        #expect(probe.stdout.split(separator: "\n").first.map(String.init) == rule.ipAddress)
        let served = try #require(leaf(in: probe.stdout), "curl must support the certs write-out variable")
        let chain = try #require(cert.certificate)
        let issued = try #require(leaf(in: chain))
        #expect(served == issued, "The proxy is still serving a different certificate")
    }

    @Test("Certificate comparison uses the leaf even when curl prints the full chain")
    func certificateChain() {
        let pem = "-----BEGIN CERTIFICATE-----\r\nAQID\r\n-----END CERTIFICATE-----"
        let chain = "192.0.2.1\nCert:\(pem)\n\(pem.replacingOccurrences(of: "AQID", with: "BAUG"))"
        #expect(leaf(in: chain) == Data([1, 2, 3]))
        #expect(leaf(in: "-----BEGIN CERTIFICATE-----\nAQID") == nil)
    }

    private func leaf(in chain: String) -> Data? {
        guard let start = chain.range(of: "-----BEGIN CERTIFICATE-----"),
            let end = chain.range(of: "-----END CERTIFICATE-----", range: start.upperBound..<chain.endIndex)
        else { return nil }
        let base64 = chain[start.upperBound..<end.lowerBound].filter { !$0.isWhitespace }
        return base64.isEmpty ? nil : Data(base64Encoded: base64)
    }
}
