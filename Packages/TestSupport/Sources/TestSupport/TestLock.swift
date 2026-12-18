/// A lock for tests in different suites, even different test targets, that change the same
/// process-wide state. Suites run in parallel, so without it one test's setup (the app log's
/// file, say) can be undone by another's teardown halfway through.
public actor TestLock {
    /// Held while a test points `AppLog` at a file of its own.
    public static let appLog = TestLock()

    private var held = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public init() {}

    /// Waits until the lock is free and takes it.
    public func acquire() async {
        guard held else { held = true; return }
        await withCheckedContinuation { waiters.append($0) }
    }

    /// Hands the lock to the next waiter, or frees it.
    public func release() {
        if waiters.isEmpty { held = false } else { waiters.removeFirst().resume() }
    }
}
