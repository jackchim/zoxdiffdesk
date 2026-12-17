import Foundation
@_exported import DiffCore

/// Options that change the produced diff; all of them are part of the diff cache key.
public struct DiffOptions: Hashable, Sendable {
    public var context = 3
    public var ignoreWhitespace = false
    public var algorithm: Algorithm = .histogram
    public var renameThreshold = 50
    /// Keep only hunk headers and counts for files past `LargeFileLimit.standard` (design plan
    /// §6.2); such files come back with `deferred` set. Off by default.
    public var deferLargeBodies = false
    public enum Algorithm: String, Sendable { case myers, minimal, patience, histogram }
    public init() {}
}

public struct Commit: Hashable, Sendable, Identifiable {
    public var oid: ObjectID
    public var parents: [ObjectID]
    public var authorName: String
    public var authorEmail: String
    public var authorDate: Date
    public var committerName: String
    public var committerDate: Date
    public var subject: String
    public var body: String

    public var id: ObjectID { oid }
    public var isMerge: Bool { parents.count > 1 }

    public init(oid: ObjectID, parents: [ObjectID], authorName: String, authorEmail: String, authorDate: Date,
                committerName: String, committerDate: Date, subject: String, body: String) {
        self.oid = oid; self.parents = parents; self.authorName = authorName; self.authorEmail = authorEmail
        self.authorDate = authorDate; self.committerName = committerName; self.committerDate = committerDate
        self.subject = subject; self.body = body
    }
}

public struct Ref: Hashable, Sendable {
    public var name: String
    public var target: ObjectID
    /// For annotated tags: the object the tag points to.
    public var peeled: ObjectID?
    public var upstream: String?

    public init(name: String, target: ObjectID, peeled: ObjectID? = nil, upstream: String? = nil) {
        self.name = name; self.target = target; self.peeled = peeled; self.upstream = upstream
    }
}

public struct RepositoryInfo: Hashable, Sendable {
    public var topLevel: URL
    public var gitDir: URL
    public var commonDir: URL
    public var isShallow: Bool
    public var objectFormat: String

    public init(topLevel: URL, gitDir: URL, commonDir: URL, isShallow: Bool, objectFormat: String) {
        self.topLevel = topLevel; self.gitDir = gitDir; self.commonDir = commonDir
        self.isShallow = isShallow; self.objectFormat = objectFormat
    }
}

/// Contract C1 (design plan appendix A.2, frozen at M1-01; see docs/contracts.md). The UI and
/// the review store depend only on this protocol, so a libgit2 backend can replace hot paths
/// later, and `FakeGitBackend` lets the UI be built and tested without git.
///
/// Error contract: unknown revisions throw `GitError.failed`; missing objects throw
/// `GitError.missingObject`; a cancelled consumer stops the underlying work.
public protocol GitBackend: Sendable {
    func repositoryInfo() async throws -> RepositoryInfo
    func resolve(_ rev: String) async throws -> ObjectID
    func log(_ revs: [String], paths: [String], skip: Int, limit: Int) async throws -> [Commit]
    /// Diff of `commit` against `parent` (`nil` = root commit), streamed one file at a time.
    func diff(from parent: ObjectID?, to commit: ObjectID, options: DiffOptions) -> AsyncThrowingStream<FileDiff, any Error>
    /// Unstaged (`staged == false`) or staged changes of the working tree.
    func worktreeDiff(staged: Bool, options: DiffOptions) -> AsyncThrowingStream<FileDiff, any Error>
    func blob(_ oid: ObjectID) async throws -> Data
    func refs() async throws -> [Ref]
}
