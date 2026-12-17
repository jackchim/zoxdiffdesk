import Foundation

/// Commands that take the index lock (staging, M2-05) wait for another git process instead of
/// failing at once (design plan §4.8). Read commands never take the lock: `ProcessRunner`
/// sets `GIT_OPTIONAL_LOCKS=0`. The lock file is never deleted.
public enum IndexLock {
    /// Retries after the first try, one `interval` apart.
    public static let retries = 3

    /// Runs `operation`; while it fails with `GitError.indexLocked`, waits `interval` and tries
    /// again, `retries` times. The last error is rethrown.
    public static func retrying<T: Sendable>(retries: Int = IndexLock.retries, interval: Duration = .seconds(1),
                                             _ operation: @Sendable () async throws -> T) async throws -> T {
        var attempt = 0
        while true {
            do {
                return try await operation()
            } catch GitError.indexLocked where attempt < retries {
                attempt += 1
                try await Task.sleep(for: interval)
            }
        }
    }

    /// The lock file of a repository's index, for "Show in Finder".
    public static func file(gitDir: URL) -> URL { gitDir.appendingPathComponent("index.lock") }
}
