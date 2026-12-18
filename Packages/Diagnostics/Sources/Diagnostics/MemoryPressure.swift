import Dispatch
import Foundation

// MARK: - Memory pressure (M3-10, design plan §8 "内存控制")

/// How hard the system is asking processes to give memory back.
public enum MemoryPressureLevel: String, Sendable {
    /// Memory is getting short: drop caches that are cheap to rebuild.
    case warning
    /// Memory is very short: drop every cache.
    case critical
}

/// Tells the app's caches when the system is short of memory.
///
/// On macOS it listens to `DispatchSource.makeMemoryPressureSource`. Caches register a purge
/// handler; on a warning or a critical event every handler runs, so highlight results, laid-out
/// text and parsed diffs are dropped and rebuilt on demand. `simulate(_:)` runs the same path,
/// which is how the tests check that a purge leaves the app working.
public final class MemoryPressureMonitor: @unchecked Sendable {
    /// The app's monitor. Call `start()` once at launch.
    public static let shared = MemoryPressureMonitor()

    /// A registered handler; the handler stays registered while the token is alive or until
    /// `cancel()`.
    public final class Token: @unchecked Sendable {
        private weak var monitor: MemoryPressureMonitor?
        private let id: Int
        fileprivate init(monitor: MemoryPressureMonitor, id: Int) { self.monitor = monitor; self.id = id }
        /// Removes the handler.
        public func cancel() { monitor?.remove(id) }
        deinit { monitor?.remove(id) }
    }

    private let lock = NSLock()
    private var handlers: [Int: (name: String, run: @Sendable (MemoryPressureLevel) -> Void)] = [:]
    private var nextID = 0
    private var events: [MemoryPressureLevel] = []
    #if canImport(Darwin)
    private var source: (any DispatchSourceMemoryPressure)?
    #endif

    /// A monitor with no handlers that is not listening yet.
    public init() {}

    /// Starts listening to the system's memory-pressure events. Does nothing off macOS.
    public func start() {
        #if canImport(Darwin)
        lock.lock(); defer { lock.unlock() }
        guard source == nil else { return }
        let s = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .global(qos: .utility))
        source = s
        s.setEventHandler { [weak self] in self?.sourceFired() }
        s.resume()
        #endif
    }

    #if canImport(Darwin)
    private func sourceFired() {
        lock.lock()
        let mask = source?.data
        lock.unlock()
        guard let mask else { return }
        if mask.contains(.critical) { handle(.critical) } else if mask.contains(.warning) { handle(.warning) }
    }
    #endif

    /// Registers `handler` under `name` (for the log). Keep the token for as long as the
    /// cache it purges lives.
    public func register(_ name: String, _ handler: @escaping @Sendable (MemoryPressureLevel) -> Void) -> Token {
        lock.lock(); defer { lock.unlock() }
        nextID += 1
        handlers[nextID] = (name, handler)
        return Token(monitor: self, id: nextID)
    }

    /// Runs every handler as if the system had sent `level`.
    public func simulate(_ level: MemoryPressureLevel) { handle(level) }

    /// The events handled so far, oldest first.
    public var handledEvents: [MemoryPressureLevel] {
        lock.lock(); defer { lock.unlock() }
        return events
    }

    /// The names of the registered handlers.
    public var handlerNames: [String] {
        lock.lock(); defer { lock.unlock() }
        return handlers.keys.sorted().compactMap { handlers[$0]?.name }
    }

    private func handle(_ level: MemoryPressureLevel) {
        lock.lock()
        events.append(level)
        let run = handlers.keys.sorted().compactMap { handlers[$0] }
        lock.unlock()
        AppLog.notice(.ui, "memory pressure \(level.rawValue): purging \(run.count) caches")
        for h in run { h.run(level) }
    }

    private func remove(_ id: Int) {
        lock.lock(); defer { lock.unlock() }
        handlers.removeValue(forKey: id)
    }
}
