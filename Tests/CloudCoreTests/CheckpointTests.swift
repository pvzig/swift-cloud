import Foundation
import Testing

@testable import CloudCore

struct CheckpointTests {
    private enum TestError: Error { case denied, partialDeployment, missing }

    private actor RecordingHome: HomeProvider {
        var data: Data?
        var rejectWrites = false
        var writes = 0

        func replace(with value: String) { data = Data(value.utf8) }
        func rejectWrites(_ value: Bool) { rejectWrites = value }

        func bootstrap(with context: Context) async throws {}
        nonisolated func isItemNotFoundError(_ error: any Error) -> Bool { error as? TestError == .missing }

        func getItem<T: HomeProviderItem>(fileName: String, with context: Context) async throws -> T {
            guard let data else { throw TestError.missing }
            return try JSONDecoder().decode(T.self, from: data)
        }

        func putItem<T: HomeProviderItem>(_ item: T, fileName: String, with context: Context) async throws {
            if rejectWrites { throw TestError.denied }
            data = try JSONEncoder().encode(item)
            writes += 1
        }
    }

    // Each stage gets its own file. The tests use a unique project directory so
    // concurrent suites cannot touch an existing developer checkout's state.
    private func context() -> Context {
        .init(
            stage: "test", project: CoreRegressionTests.TestProject(), package: .init(name: "test-\(UUID())"),
            store: .init(), builder: .init())
    }

    @Test func partiallyAppliedFailurePublishesAndRethrows() async throws {
        let context = context()
        let checkpoint = StackCheckpoint(context: context)
        defer { try? FileManager.default.removeItem(at: checkpoint.file.deletingLastPathComponent()) }
        let home = RecordingHome()
        await home.replace(with: "1")
        let base = try await checkpoint.restore(from: home, context: context, retryPublication: true)
        await #expect(throws: TestError.partialDeployment) {
            try await checkpoint.withMutation(home: home, context: context, baseDigest: base) {
                try Data("2".utf8).write(to: checkpoint.file)
                throw TestError.partialDeployment
            }
        }
        #expect(await home.data == Data("2".utf8))
        #expect(await home.writes == 1)
    }

    @Test(arguments: [false, true])
    func rejectedPublicationPreservesCheckpoint(remoteChanged: Bool) async throws {
        let context = context()
        let checkpoint = StackCheckpoint(context: context)
        defer { try? FileManager.default.removeItem(at: checkpoint.file.deletingLastPathComponent()) }
        let home = RecordingHome()
        await home.replace(with: "1")
        let base = try await checkpoint.restore(from: home, context: context, retryPublication: true)
        await home.rejectWrites(true)
        await #expect(throws: StackCheckpoint.Failure.self) {
            try await checkpoint.withMutation(home: home, context: context, baseDigest: base) {
                try Data("2".utf8).write(to: checkpoint.file)
            }
        }
        await home.rejectWrites(false)
        _ = try await checkpoint.restore(from: home, context: context, retryPublication: false)
        #expect(try Data(contentsOf: checkpoint.file) == Data("2".utf8))
        #expect(await home.writes == 0)

        if remoteChanged {
            await home.replace(with: "3")
            await #expect(throws: StackCheckpoint.Failure.self) {
                _ = try await checkpoint.restore(from: home, context: context, retryPublication: true)
            }
            #expect(await home.data == Data("3".utf8))
            #expect(try Data(contentsOf: checkpoint.file) == Data("2".utf8))
        } else {
            _ = try await checkpoint.restore(from: home, context: context, retryPublication: true)
            _ = try await checkpoint.restore(from: home, context: context, retryPublication: true)
            #expect(await home.writes == 1)
            #expect(await home.data == Data("2".utf8))
        }
    }
}
