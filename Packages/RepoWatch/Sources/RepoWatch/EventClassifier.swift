/// What a file-system event inside a repository means for the UI (design plan §7.4).
public enum RepoChange: Equatable, Sendable {
    /// Refs moved (commit, checkout, fetch): reload history.
    case refs
    /// The index changed: reload staged diff.
    case index
    /// A tracked or untracked working-tree file changed: reload unstaged diff.
    case worktree
    /// Noise git produces while working (lock files, object writes): ignore.
    case ignored
}

/// Classifies FSEvents paths relative to the repository root.
public struct EventClassifier: Sendable {
    public init() {}

    /// - Parameter path: path relative to the working-tree root, using `/`.
    public func classify(_ path: String) -> RepoChange {
        guard path == ".git" || path.hasPrefix(".git/") else { return .worktree }
        let inner = path.dropFirst(min(path.count, 5))
        if inner.hasSuffix(".lock") || inner.hasPrefix("objects/") || inner.hasPrefix("logs/") { return .ignored }
        if inner == "index" { return .index }
        if inner == "HEAD" || inner == "packed-refs" || inner.hasPrefix("refs/") || inner == "FETCH_HEAD" { return .refs }
        return .ignored
    }

    /// Collapses a batch of paths into the set of reloads needed.
    public func classify<S: Sequence>(batch: S) -> Set<RepoChange> where S.Element == String {
        var out = Set<RepoChange>()
        for p in batch where classify(p) != .ignored { out.insert(classify(p)) }
        return out
    }
}
