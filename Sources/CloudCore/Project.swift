import ArgumentParser
import ConsoleKitTerminal

public protocol Project: Sendable {
    init()

    var name: String { get }

    var home: any HomeProvider { get }

    var providers: [Provider] { get }

    func build() async throws -> Outputs
}

extension Project {
    public var name: String {
        ""
    }

    public var providers: [Provider] {
        []
    }

    public var home: any HomeProvider {
        .local()
    }
}

extension Project {
    public static func main() async throws {
        do {
            var parsed = try Command.parseAsRoot()
            guard let command = parsed as? any Command.RunCommand else {
                try parsed.run()
                return
            }
            let context = try await Context(
                stage: command.stage(),
                project: Self(),
                package: .current(),
                store: .init(),
                builder: .init()
            )
            try await command.execute(context: context)
        } catch {
            Command.exit(withError: error)
        }
    }
}
