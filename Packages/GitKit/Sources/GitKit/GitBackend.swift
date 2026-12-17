import Foundation
@_exported import DiffCore

/// Options that change the produced diff; all of them are part of the diff cache key.
public struct DiffOptions: Hashable, Sendable {
    public var context = 3
    public var ignoreWhitespace = false
    public var algorithm: Algorithm = .histogram
    public var renameThreshold = 50
    public enum Algorithm: String, Sendable { case myers, minimal, patience, histogram }
    public init() {}
}

public struct Commit: Hashable, Sendable {
    public var oid: ObjectID
    public var parents: [ObjectID]
    public var authorName: String
    public var authorEmail: String
    public var authorDate: Date
    public var committerName: String
    public var committerDate: Date
    public var subject: String
    public var body: String
}

public struct Ref: Hashable, Sendable {
    public var name: String
    public var target: ObjectID
    /// For annotated tags: the object the tag points to.
    public var peeled: ObjectID?
    public var upstream: String?
}

public struct RepositoryInfo: Hashable, Sendable {
    public var topLevel: URL
    public var gitDir: URL
    public var commonDir: URL
    public var isShallow: Bool
    public var objectFormat: String
}

/// Contract C1 (design plan appendix A.2). The UI and the review store depend only on this
/// protocol, so a libgit2 backend can replace hot paths later.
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
