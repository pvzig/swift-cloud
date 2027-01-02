import Foundation

enum SDKResources {
    static let environmentKey = "SWIFT_CLOUD_SDK_RESOURCES"
    static let relativeDirectory = ".cloud/sdk"
    static let filename = "Resources.swift"

    static var sourcePath: String { "\(Context.cloudSDKResourcesDirectory)/\(filename)" }

    enum GenerationError: Error, Equatable, CustomStringConvertible {
        case duplicateIdentifier(String)
        case emptyIdentifier(String)
        case duplicateEnvironmentKey(String)

        var description: String {
            switch self {
            case .duplicateIdentifier(let identifier):
                "Multiple resource links or properties generate the Swift identifier '\(identifier)'."
            case .duplicateEnvironmentKey(let key):
                "Multiple link properties generate the environment key '\(key)'."
            case .emptyIdentifier(let name):
                "Resource link or property '\(name)' has no characters suitable for a Swift identifier."
            }
        }
    }

    static func source(for links: [LinkProperties]) throws -> String {
        var declarations: [String: String] = [:]
        var environmentKeys = Set<String>()
        for link in links {
            let typeName = try identifier(link.name.description, isType: true)
            guard declarations[typeName] == nil else {
                throw GenerationError.duplicateIdentifier(typeName)
            }
            var properties: [String: String] = [:]
            for key in link.properties.keys.sorted() {
                let name = try identifier(key, isType: false)
                guard properties[name] == nil else {
                    throw GenerationError.duplicateIdentifier("\(typeName).\(name)")
                }
                let environmentKey = try link.environmentKey(key, registeringIn: &environmentKeys)
                properties[name] =
                    "        public static let `\(name)` = \"\(environmentKey)\".linkedResourceValue"
            }
            declarations[typeName] = (["    public enum `\(typeName)` {"] + properties.values.sorted() + ["    }"])
                .joined(separator: "\n")
        }
        // Keep the Cloud type lookup outside the accessor scope: a link or property may itself be named Cloud.
        let preamble = """
            private extension Swift.String {
                var linkedResourceValue: Swift.String { Cloud.env(self)! }
            }

            extension Cloud.Resource {
            """
        return ([preamble] + declarations.values.sorted() + ["}", ""]).joined(separator: "\n")
    }

    private static func identifier(_ raw: String, isType: Bool) throws -> String {
        let identifier: String
        if !isType, raw != "_", let first = raw.unicodeScalars.first,
            first.properties.isXIDStart || first == "_" || raw.first?.isNumber == true,
            raw.unicodeScalars.allSatisfy({ $0.properties.isXIDContinue })
        {
            identifier = raw
        } else {
            let words = tokenize(raw).split(separator: "-")
            guard let first = words.first else { throw GenerationError.emptyIdentifier(raw) }
            identifier = (isType ? first.capitalized : String(first)) + words.dropFirst().map(\.capitalized).joined()
        }
        guard let first = identifier.first else { throw GenerationError.emptyIdentifier(raw) }
        return first.isNumber ? "_\(identifier)" : identifier
    }

    /// Replace the build input atomically and preserve its timestamp for incremental builds.
    static func write(_ links: [LinkProperties], to file: URL) throws {
        let data = Data(try source(for: links).utf8)
        if (try? Data(contentsOf: file)) == data { return }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
    }
}

func writeSDKResources(_ links: [LinkProperties]) throws {
    try SDKResources.write(links, to: URL(filePath: SDKResources.sourcePath))
}
