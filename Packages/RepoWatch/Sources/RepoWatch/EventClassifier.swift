/// What a file-system event inside a repository means for the UI (design plan §4.6).
public enum RepoChange: Hashable, Sendable {
    /// A branch, tag or remote ref moved (commit, fetch, branch, tag): reload history.
    case refsChanged
    /// HEAD now points somewhere else (checkout, switch, reset): reload history and selection.
    case headMoved
    /// The index changed: reload the staged diff.
    case indexChanged
    /// A working-tree file changed: reload the unstaged diff.
    case worktreeChanged
}

/// Where a repository keeps its files. In a linked worktree `gitDir` holds HEAD and the index
/// while `commonDir` holds refs; in an ordinary repository they are the same directory.
public struct RepoLayout: Hashable, Sendable {
    public var topLevel: String
    public var gitDir: String
    public var commonDir: String

    /// Paths are absolute, without a trailing slash, with symbolic links resolved the way
    /// FSEvents reports them (for example `/private/var/…` rather than `/var/…`).
    public init(topLevel: String, gitDir: String, commonDir: String) {
        func clean(_ s: String) -> String { s.count > 1 && s.hasSuffix("/") ? String(s.dropLast()) : s }
        self.topLevel = clean(topLevel); self.gitDir = clean(gitDir); self.commonDir = clean(commonDir)
    }
}

/// Classifies absolute FSEvents paths (design plan §4.6): HEAD, refs, packed-refs and index
/// count; lock files, objects and logs are noise git makes while working.
public struct EventClassifier: Sendable {
    public let layout: RepoLayout

    public init(layout: RepoLayout) { self.layout = layout }

    /// `nil` means the event changes nothing the app shows.
    public func classify(_ path: String) -> RepoChange? {
        if let inner = Self.relative(path, to: layout.gitDir) {
            if let c = Self.gitDirChange(inner, own: true) { return c }
        }
        if layout.commonDir != layout.gitDir, let inner = Self.relative(path, to: layout.commonDir) {
            return Self.gitDirChange(inner, own: false)
        }
        if Self.relative(path, to: layout.gitDir) != nil || Self.relative(path, to: layout.commonDir) != nil { return nil }
        guard let inner = Self.relative(path, to: layout.topLevel) else { return nil }
        // A nested `.git` (a submodule's or the main one seen from the top level) is not a file
        // the working-tree view shows.
        if inner == ".git" || inner.hasPrefix(".git/") || inner.contains("/.git/") || inner.hasSuffix("/.git") { return nil }
        return .worktreeChanged
    }

    /// Collapses a batch of paths into the set of reloads needed.
    public func classify<S: Sequence>(batch: S) -> Set<RepoChange> where S.Element == String {
        Set(batch.compactMap(classify))
    }

    /// The path below `root`, `""` for the root itself, or `nil` when it is outside.
    static func relative(_ path: String, to root: String) -> String? {
        if path == root { return "" }
        let prefix = root.hasSuffix("/") ? root : root + "/"
        return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : nil
    }

    /// `own`: this is the worktree's own git directory (HEAD, index); otherwise the shared one.
    static func gitDirChange(_ inner: String, own: Bool) -> RepoChange? {
        if inner.hasSuffix(".lock") || inner.hasPrefix("objects/") || inner.hasPrefix("logs/") { return nil }
        if own && inner == "HEAD" { return .headMoved }
        if own && inner == "index" { return .indexChanged }
        if inner == "packed-refs" || inner.hasPrefix("refs/") || inner == "FETCH_HEAD" { return .refsChanged }
        return nil
    }
}
