#if canImport(CoreServices)
import CoreServices
import Foundation

/// FSEvents on a repository (design plan §4.6, M2-02): its git directory and, in a linked
/// worktree, the shared one; the working tree only while the "uncommitted changes" view needs
/// it. Changes come out of `changes` in 300 ms batches.
///
/// Working-tree paths are not filtered against `.gitignore` here, because RepoWatch starts no
/// processes; the app filters them with `git check-ignore` before reloading.
public final class RepoWatcher: @unchecked Sendable {
    /// Sorts reported paths into kinds of change.
    public let classifier: EventClassifier
    /// Merges the kinds of change into 300 ms batches.
    public let coalescer: ChangeCoalescer
    /// Batches of changes, one per 300 ms window.
    public var changes: AsyncStream<Set<RepoChange>> { coalescer.batches }

    private let queue = DispatchQueue(label: "RepoWatcher")
    private var stream: FSEventStreamRef?
    private let lock = NSLock()

    /// - Parameter watchWorkingTree: also report working-tree file changes.
    public init(layout: RepoLayout, watchWorkingTree: Bool, window: Duration = .milliseconds(300)) {
        let resolved = RepoLayout(topLevel: Self.resolve(layout.topLevel), gitDir: Self.resolve(layout.gitDir),
                                  commonDir: Self.resolve(layout.commonDir))
        classifier = EventClassifier(layout: resolved)
        coalescer = ChangeCoalescer(window: window)
        var roots = Set([resolved.gitDir, resolved.commonDir])
        if watchWorkingTree { roots.insert(resolved.topLevel) }
        start(paths: Array(roots).sorted())
    }

    deinit { stop() }

    /// Stops the stream and ends `changes`.
    public func stop() {
        lock.lock()
        let s = stream
        stream = nil
        lock.unlock()
        if let s {
            FSEventStreamStop(s)
            FSEventStreamInvalidate(s)
            FSEventStreamRelease(s)
        }
        coalescer.finish()
    }

    /// FSEvents reports real paths (`/private/var/…`), so the roots are resolved the same way,
    /// with `realpath(3)`: Foundation's `resolvingSymlinksInPath` strips a leading `/private`,
    /// which would leave the roots unlike the reported paths.
    static func resolve(_ path: String) -> String {
        guard let real = realpath(path, nil) else { return path }
        defer { free(real) }
        return String(cString: real)
    }

    private func start(paths: [String]) {
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, eventPaths, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<RepoWatcher>.fromOpaque(info).takeUnretainedValue()
            let array = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as NSArray
            let paths = (0..<count).compactMap { array[$0] as? String }
            watcher.received(paths)
        }
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer
                           | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagWatchRoot)
        guard let s = FSEventStreamCreate(kCFAllocatorDefault, callback, &context, paths as CFArray,
                                          FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.05, flags) else { return }
        FSEventStreamSetDispatchQueue(s, queue)
        FSEventStreamStart(s)
        lock.lock()
        stream = s
        lock.unlock()
    }

    private func received(_ paths: [String]) {
        let batch = classifier.classify(batch: paths.map(Self.trimmed))
        guard !batch.isEmpty else { return }
        coalescer.add(batch)
    }

    static func trimmed(_ p: String) -> String { p.count > 1 && p.hasSuffix("/") ? String(p.dropLast()) : p }
}
#endif
