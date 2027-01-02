extension AWS {
    public struct SecureDomainName: AWSComponent {
        public let domainName: DomainName
        public let certificate: AWS.TLSCertificate
        public let validation: AWS.TLSCertificate.Validation
        public let validationRecord: any DNSProviderRecord

        public var name: Output<String> {
            "\(domainName.hostname)"
        }

        public var hostname: Output<String> {
            "\(domainName.hostname)"
        }

        public init(
            domainName: DomainName,
            options: Resource.Options? = nil,
            context: Context = .current
        ) {
            self.domainName = domainName

            let certificate = AWS.TLSCertificate(
                hostname: domainName.hostname,
                options: options,
                context: context
            )

            self.certificate = certificate

            // The DNS provider protocol resolves its context from the task.
            validationRecord = Context.$current.withValue(context) {
                domainName.dns.createRecord(
                    type: .input(certificate.domainValidationOptions[0].resourceRecordType),
                    name: certificate.domainValidationOptions[0].resourceRecordName,
                    target: certificate.domainValidationOptions[0].resourceRecordValue,
                    ttl: .seconds(60)
                )
            }

            validation = AWS.TLSCertificate.Validation(
                certificate: certificate,
                validationRecord: validationRecord
            )
        }
    }
}
