import Foundation
import Testing
import DiffCore
import GitKit
import ReviewStore
import TestSupport

/// M1-09: the same repository opened from another path keeps its review data.
struct RecentRepositoriesTests {
    @Test func listIsKeyedByIdentity() throws {
        var list = RecentRepositories(limit: 3)
        let t = Date(timeIntervalSince1970: 1_000)
        list.opened(.init(identity: "a", displayName: "A", path: "/a", openedAt: t))
        list.opened(.init(identity: "b", displayName: "B", path: "/b", openedAt: t))
        list.opened(.init(identity: "a", displayName: "A", path: "/moved/a", openedAt: t))
        #expect(list.items.map(\.path) == ["/moved/a", "/b"])
        list.opened(.init(identity: "c", displayName: "C", path: "/c", openedAt: t))
        list.opened(.init(identity: "d", displayName: "D", path: "/d", openedAt: t))
        #expect(list.items.map(\.identity) == ["d", "c", "a"])
        list.remove(identity: "c")

        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("zdd-recent-\(UUID().uuidString)/recent.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        try list.save(to: file)
        #expect(RecentRepositories.load(from: file, limit: 3) == list)
        #expect(RecentRepositories.load(from: file.appendingPathExtension("missing")).items.isEmpty)
    }

    @Test func reviewDataFollowsTheRepositoryToANewPath() async throws {
        let repo = try TestRepo()
        try repo.write("a.swift", "let a = 1\n")
        let commit = try #require(ObjectID(hex: try repo.commit("one")))
        let moved = try repo.clone(as: "moved-copy")
        let opener = RepositoryOpener(git: try await GitLocator().locate(), blobPoolSize: 0)
        let store = try ReviewStore(inMemory: { Date(timeIntervalSince1970: 1_000) })

        guard case .opened(let first) = try await opener.open(repo.url) else { Issue.record("not opened"); return }
        let id1 = try await store.repository(identity: first.identity.value, displayName: "repo", path: repo.url.path)
        try await store.setViewed(true, repo: id1, commit: commit, path: "a.swift", blob: nil)
        try await store.setStatus(.approved, repo: id1, commit: commit)

        guard case .opened(let second) = try await opener.open(moved) else { Issue.record("not opened"); return }
        let id2 = try await store.repository(identity: second.identity.value, displayName: "moved-copy", path: moved.path)
        #expect(id1 == id2)
        #expect(try await store.viewedFiles(repo: id2, commit: commit).keys.sorted() == ["a.swift"])
        #expect(try await store.status(repo: id2, commit: commit) == .approved)
        #expect(try await store.repositories().first?.lastPath == moved.path)
    }
}
