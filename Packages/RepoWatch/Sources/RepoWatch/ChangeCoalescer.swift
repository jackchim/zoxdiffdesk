import Dispatch
import Foundation

/// Merges a burst of changes into one batch (design plan §4.6): the first change opens a
/// 300 ms window, every change inside it joins the batch, and the batch is sent when the
/// window closes. A fixed window, not a quiet period, so a stream of writes (a long checkout)
/// still reports within the window plus FSEvents' own latency.
///
/// The window is timed on a private dispatch queue, not with `Task.sleep`, so a batch is sent
/// on time even when Swift's shared thread pool is busy with other work.
public final class ChangeCoalescer: @unchecked Sendable {
    /// How long a window stays open after its first change.
    public let window: Duration
    /// One element per closed window.
    public let batches: AsyncStream<Set<RepoChange>>

    private let continuation: AsyncStream<Set<RepoChange>>.Continuation
    private let queue = DispatchQueue(label: "ZoxDiffDesk.ChangeCoalescer")
    private let lock = NSLock()
    private var pending: Set<RepoChange> = []
    private var windowOpen = false
    private var finished = false

    /// Creates a coalescer with the given window.
    public init(window: Duration = .milliseconds(300)) {
        self.window = window
        (batches, continuation) = AsyncStream<Set<RepoChange>>.makeStream(bufferingPolicy: .unbounded)
    }

    /// Adds changes; empty input, and input after `finish()`, is ignored. Safe from any thread.
    public func add(_ changes: Set<RepoChange>) {
        guard !changes.isEmpty else { return }
        let opens: Bool = lock.withLock {
            guard !finished else { return false }
            pending.formUnion(changes)
            guard !windowOpen else { return false }
            windowOpen = true
            return true
        }
        guard opens else { return }
        let parts = window.components
        let nanoseconds = Int(parts.seconds) * 1_000_000_000 + Int(parts.attoseconds / 1_000_000_000)
        queue.asyncAfter(deadline: .now() + .nanoseconds(nanoseconds)) { [self] in flush() }
    }

    /// Sends what is pending now (used when the window closes, and when the watcher stops).
    public func flush() {
        let batch: Set<RepoChange> = lock.withLock {
            windowOpen = false
            defer { pending = [] }
            return pending
        }
        if !batch.isEmpty { continuation.yield(batch) }
    }

    /// Sends what is pending and ends the stream.
    public func finish() {
        flush()
        lock.withLock { finished = true }
        continuation.finish()
    }
}
