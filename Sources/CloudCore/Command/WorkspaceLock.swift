import Foundation

#if canImport(Darwin)
    import Darwin
#else
    import Glibc
#endif

/// SwiftPM release binaries, deployment archives and Docker build contexts are
/// shared by stages in one checkout. Hold the lock until Pulumi finishes reading
/// them. The OS releases it on process exit, including abnormal termination.
enum WorkspaceLock {
    static func withLock<T>(at directory: String, operation: () async throws -> T) async throws -> T {
        try Files.createDirectory(atPath: directory)
        let descriptor = open("\(directory)/command.lock", O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { _ = close(descriptor) }
        while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            let code = errno
            guard code == EWOULDBLOCK || code == EINTR else { throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO) }
            try await Task.sleep(for: .milliseconds(100))
        }
        try Task.checkCancellation()
        return try await operation()
    }
}
