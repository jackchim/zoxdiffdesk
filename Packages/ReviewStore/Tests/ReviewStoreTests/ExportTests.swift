import Foundation
import Testing
import DiffCore
import ReviewStore

private func oid(_ c: Character) -> ObjectID { ObjectID(hex: String(repeating: c, count: 40))! }

/// M2-15: JSON and Markdown export, and import (US-15).
struct ExportTests {
    private final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var t: Double = 1_800_000_000.25
        func next() -> Date { lock.lock(); defer { lock.unlock() }; t += 1.5; return Date(timeIntervalSince1970: t) }
    }

    /// US-15's review: 3 comments, 2 viewed files, a status; plus a range session.
    private static func filled() async throws -> (ReviewStore, Int64) {
        let clock = Clock()
        let store = try ReviewStore(inMemory: { clock.next() })
        let repo = try await store.repository(identity: "id-1", displayName: "demo", path: "/tmp/demo")
        try await store.setStatus(.changesRequested, repo: repo, commit: oid("c"))
        try await store.setViewed(true, repo: repo, commit: oid("c"), path: "a.swift", blob: oid("1"))
        try await store.setViewed(true, repo: repo, commit: oid("c"), path: "b.swift", blob: nil)
        let t1 = try await store.addThread(NewThread(commit: oid("c"), path: "a.swift", side: .new, lines: 3...4,
                                                     anchorHash: "h1", body: "Why **this**?", author: "Ann"), repo: repo)
        try await store.addComment(thread: t1, body: "Because.\n\nSee {{author}}", author: "Bo")
        let t2 = try await store.addThread(NewThread(commit: oid("c"), path: "b.swift", side: .old, lines: 9...9,
                                                     anchorHash: "h2", body: "Gone?", author: "Ann"), repo: repo)
        try await store.setResolved(true, thread: t2)
        let s = try await store.session(repo: repo, kind: .range, base: "main", head: "feature")
        try await store.recordOpened(base: oid("b"), head: oid("d"), session: s.id)
        try await store.setStatus(.approved, session: s.id)
        try await store.setViewed(true, session: s.id, path: "x.swift", blob: oid("2"))
        _ = try await store.addThread(NewThread(commit: oid("d"), path: "x.swift", side: .new, lines: 7...7,
                                                anchorHash: "h3", body: "Nice", author: "Cy"),
                                      repo: repo, session: s.id, base: oid("b"))
        return (store, repo)
    }

    @Test func testUS15_jsonRoundTripIntoEmptyDatabase() async throws {
        let (store, repo) = try await Self.filled()
        let original = try await store.exportAll(repo: repo, appVersion: "0.0.1")
        #expect(original.reviews.count == 2)
        #expect(original.reviews[0].kind == .commit && original.reviews[0].threads.flatMap(\.comments).count == 3)
        #expect(original.reviews[0].viewed.count == 2)
        let data = try original.jsonData()
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("\"schemaVersion\" : 1"))
        #expect(text.contains("\"appVersion\" : \"0.0.1\""))

        let empty = try ReviewStore(inMemory: { Date(timeIntervalSince1970: 1_900_000_000) })
        let summary = try await empty.importReviews(try ReviewExport.decode(data))
        #expect(summary.reviews == 2 && summary.threads == 3 && summary.comments == 4 && summary.viewed == 3)
        let repos = try await empty.repositories()
        let newRepo = try #require(repos.first?.id)
        #expect(repos.first?.identity == "id-1" && repos.first?.lastPath == nil)
        var back = try await empty.exportAll(repo: newRepo, appVersion: "0.0.1")
        back.exportedAt = original.exportedAt
        #expect(back == original)

        // Importing the same file again adds nothing.
        let again = try await empty.importReviews(try ReviewExport.decode(data))
        #expect(again.threads == 0 && again.comments == 0)
        var twice = try await empty.exportAll(repo: newRepo, appVersion: "0.0.1")
        twice.exportedAt = original.exportedAt
        #expect(twice == original)
    }

    @Test func testSingleCommitAndSessionExports() async throws {
        let (store, repo) = try await Self.filled()
        let one = try await store.export(repo: repo, commit: oid("c"), appVersion: "x")
        #expect(one.reviews.map(\.kind) == [.commit] && one.reviews[0].status == .changesRequested)
        let sessions = try await store.sessions(repo: repo)
        let s = try await store.export(session: try #require(sessions.first?.id), appVersion: "x")
        #expect(s.reviews.count == 1)
        let r = s.reviews[0]
        #expect(r.kind == .range && r.title == "main...feature" && r.status == .approved)
        #expect(r.baseOid == oid("b").hex && r.headOid == oid("d").hex)
        #expect(r.threads.map(\.path) == ["x.swift"] && r.threads[0].headOid == oid("d").hex)
        #expect(r.viewed.map(\.path) == ["x.swift"])
    }

    @Test func testVersionsAndDamagedFiles() async throws {
        let (store, repo) = try await Self.filled()
        let data = try await store.exportAll(repo: repo, appVersion: "0.0.1").jsonData()
        let newer = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\"schemaVersion\" : 1", with: "\"schemaVersion\" : 2")
        #expect(throws: ReviewExport.ImportError.newerVersion(found: 2, supported: 1)) {
            try ReviewExport.decode(Data(newer.utf8))
        }
        let older = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\"schemaVersion\" : 1", with: "\"schemaVersion\" : -1")
        #expect(throws: ReviewExport.ImportError.olderVersion(found: -1, supported: 1)) {
            try ReviewExport.decode(Data(older.utf8))
        }
        #expect(throws: ReviewExport.ImportError.self) { try ReviewExport.decode(Data("{\"hello\": 1}".utf8)) }
        // Unknown fields are ignored (adding optional fields keeps the version).
        let extra = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\"schemaVersion\" : 1", with: "\"futureField\" : true, \"schemaVersion\" : 1")
        #expect(try ReviewExport.decode(Data(extra.utf8)).reviews.count == 2)
    }

    @Test func testMarkdownGroupsByFileWithSnippets() async throws {
        let (store, repo) = try await Self.filled()
        let e = try await store.exportAll(repo: repo, appVersion: "0.0.1")
        let md = ReviewMarkdown.render(e) { _, t in t.path == "a.swift" ? ["let a = 1", "let b = `x`"] : nil }
        #expect(md.hasPrefix("# Code review: demo\n"))
        #expect(md.contains("## cccccccccc\n\n**Status:** Changes requested · **Files viewed:** 2 · **Unresolved:** 1 of 2"))
        #expect(md.contains("### `a.swift`\n\n**Line 3–4** (new)\n\n```swift\nlet a = 1\nlet b = `x`\n```\n"))
        #expect(md.contains("**Line 9** (old) · resolved"))
        #expect(md.contains("> **Ann** · 2027-01-15"))
        #expect(md.contains("> Because.\n>\n> See {{author}}"))      // text is never read as a placeholder
        #expect(md.contains("## main...feature"))
        let fileA = try #require(md.range(of: "### `a.swift`")), fileB = try #require(md.range(of: "### `b.swift`"))
        #expect(fileA.lowerBound < fileB.lowerBound)
    }

    @Test func testTemplateFill() {
        #expect(MarkdownTemplate.fill("{{a}}-{{b}}-{{c}}-{{", ["a": "{{b}}", "b": "2"]) == "{{b}}-2-{{c}}-{{")
    }
}
