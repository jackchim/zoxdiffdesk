/// Merges a burst of changes into one batch (design plan §4.6): the first change opens a
/// 300 ms window, every change inside it joins the batch, and the batch is sent when the
/// window closes. A fixed window, not a quiet period, so a stream of writes (a long checkout)
/// still reports within the window plus FSEvents' own latency.
public actor ChangeCoalescer {
    public let window: Duration
    private var pending: Set<RepoChange> = []
    private var timer: Task<Void, Never>?
    private let continuation: AsyncStream<Set<RepoChange>>.Continuation
    /// One element per closed window.
    public nonisolated let batches: AsyncStream<Set<RepoChange>>

    public init(window: Duration = .milliseconds(300)) {
        self.window = window
        (batches, continuation) = AsyncStream<Set<RepoChange>>.makeStream(bufferingPolicy: .unbounded)
    }

    /// Adds changes; empty input is ignored.
    public func add(_ changes: Set<RepoChange>) {
        guard !changes.isEmpty else { return }
        pending.formUnion(changes)
        guard timer == nil else { return }
        let window = self.window
        timer = Task { [weak self] in
            try? await Task.sleep(for: window)
            await self?.flush()
        }
    }

    /// Sends what is pending now (used when the window closes, and when the watcher stops).
    public func flush() {
        timer = nil
        guard !pending.isEmpty else { return }
        continuation.yield(pending)
        pending = []
    }

    /// Ends the stream.
    public func finish() {
        timer?.cancel()
        timer = nil
        continuation.finish()
    }
}
