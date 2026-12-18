import DiffCore
import Foundation
import Testing
@testable import GitKit
import TestSupport

/// 1.1-01 and 1.1-02 (US-19): Git LFS pointers and submodule changes read from real diffs.
@Suite(.timeLimit(.minutes(2)))
struct PointerTests {
    static func pointer(_ oid: Character, _ size: Int) -> String {
        "version https://git-lfs.github.com/spec/v1\noid sha256:\(String(repeating: oid, count: 64))\nsize \(size)\n"
    }

    @Test func lfsPointersAreRecognised() async throws {
        let repo = try TestRepo()
        try repo.write("model.bin", Self.pointer("a", 1_200_000))
        try repo.write("notes.txt", "version https://git-lfs.github.com/spec/v1\nnot a pointer\n")
        let first = try repo.commit("add")
        try repo.write("model.bin", Self.pointer("b", 1_500_000))
        try repo.write("notes.txt", "version https://git-lfs.github.com/spec/v1\nstill not a pointer\n")
        let second = try repo.commit("change")
        try repo.remove("model.bin")
        let third = try repo.commit("remove")

        let b = try await backend(repo)
        func files(_ c: String, _ p: String?) async throws -> [String: FileDiff] {
            let commit = try #require(ObjectID(hex: c))
            let parent = p.flatMap { ObjectID(hex: $0) }
            let out = try await b.collect(b.diff(from: parent, to: commit, options: DiffOptions()))
            return Dictionary(uniqueKeysWithValues: out.compactMap { f in f.newPath.map { ($0.description, f) } })
        }
        let added = try await files(first, nil)
        let a = LFSPointer(oid: String(repeating: "a", count: 64), size: 1_200_000)
        let bp = LFSPointer(oid: String(repeating: "b", count: 64), size: 1_500_000)
        #expect(try #require(added["model.bin"]?.lfsPointers).old == nil)
        #expect(try #require(added["model.bin"]?.lfsPointers).new == a)
        #expect(added["notes.txt"]?.lfsPointers == nil)

        let changed = try await files(second, first)
        let pair = try #require(changed["model.bin"]?.lfsPointers)
        #expect(pair.old == a && pair.new == bp)
        #expect(changed["notes.txt"]?.lfsPointers == nil)

        let removed = try await files(third, second)
        let gone = try #require(removed["model.bin"]?.lfsPointers)
        #expect(gone.old == bp && gone.new == nil)

        let rows = DisplayRowBuilder().rows(for: Array(changed.values).sorted { ($0.newPath?.description ?? "") < ($1.newPath?.description ?? "") })
        #expect(rows.contains(.placeholder(file: 0, reason: .lfsPointer(old: a, new: bp))))
        #expect(!rows.contains { if case .placeholder(1, _) = $0 { true } else { false } })
    }

    /// A superproject `top` with submodule `s` from `sub`, which has three commits.
    struct Fixture {
        let sub: TestRepo
        let top: TestRepo
        let c: [String]   // the submodule's commits, oldest first
        func checkout(_ commit: String) throws {
            let (status, _, err) = try TestRepo.exec(top.git, ["checkout", "-q", commit], cwd: top.file("s"))
            guard status == 0 else { throw NSError(domain: "checkout", code: Int(status), userInfo: [NSLocalizedDescriptionKey: String(decoding: err, as: UTF8.self)]) }
        }
    }

    static func fixture() throws -> Fixture {
        let sub = try TestRepo(name: "sub")
        var c: [String] = []
        for i in 1...3 {
            try sub.write("f.txt", "\(i)\n")
            c.append(try sub.commit("sub commit \(i)"))
        }
        let top = try TestRepo(name: "top")
        try top.write("readme", "top\n")
        try top.commit("init")
        try top.run(["-c", "protocol.file.allow=always", "submodule", "add", "-q", sub.url.path, "s"])
        return Fixture(sub: sub, top: top, c: c)
    }

    @Test func submoduleChangesListTheirCommits() async throws {
        let fx = try Self.fixture()
        let added = try fx.top.commit("add submodule")
        try fx.checkout(fx.c[0])
        let rewound = try fx.top.commit("rewind")
        try fx.checkout(fx.c[2])
        let forward = try fx.top.commit("forward")
        let b = try await backend(fx.top)
        let s = GitPath("s")
        let c = try fx.c.map { try #require(ObjectID(hex: $0)) }

        func gitlink(_ commit: String, _ parent: String) async throws -> FileDiff {
            let files = try await b.collect(b.diff(from: ObjectID(hex: parent), to: try #require(ObjectID(hex: commit)), options: DiffOptions()))
            return try #require(files.first { $0.newPath == s })
        }
        let first = try await b.collect(b.diff(from: nil, to: try #require(ObjectID(hex: added)), options: DiffOptions()))
        let addedLink = try #require(first.first { $0.newPath == s })
        #expect(addedLink.submoduleChange == SubmoduleChange(old: nil, new: c[2]))
        #expect(addedLink.lfsPointers == nil)

        let back = try #require(try await gitlink(rewound, added).submoduleChange)
        #expect(back == SubmoduleChange(old: c[2], new: c[0]))
        let backLog = try await b.submoduleLog(path: s, from: c[2], to: c[0], limit: 50)
        #expect(backLog == .commits(added: [], removed: [SubmoduleCommit(oid: c[2], subject: "sub commit 3"),
                                                       SubmoduleCommit(oid: c[1], subject: "sub commit 2")], truncated: false))

        let ahead = try #require(try await gitlink(forward, rewound).submoduleChange)
        #expect(ahead == SubmoduleChange(old: c[0], new: c[2]))
        let aheadLog = try await b.submoduleLog(path: s, from: c[0], to: c[2], limit: 50)
        #expect(aheadLog == .commits(added: [SubmoduleCommit(oid: c[2], subject: "sub commit 3"),
                                             SubmoduleCommit(oid: c[1], subject: "sub commit 2")], removed: [], truncated: false))
        let short = try await b.submoduleLog(path: s, from: c[0], to: c[2], limit: 1)
        #expect(short == .commits(added: [SubmoduleCommit(oid: c[2], subject: "sub commit 3")], removed: [], truncated: true))

        // The summary row carries the log the review read.
        let files = try await b.collect(b.diff(from: ObjectID(hex: rewound), to: try #require(ObjectID(hex: forward)), options: DiffOptions()))
        let f = try #require(files.firstIndex { $0.newPath == s })
        let rows = DisplayRowBuilder(submoduleLogs: [f: aheadLog]).rows(for: files)
        #expect(rows.contains(.placeholder(file: f, reason: .submodule(SubmoduleChange(old: c[0], new: c[2], log: aheadLog)))))
        // Asked for as text, the gitlink shows its "Subproject commit" lines.
        let text = DisplayRowBuilder(pointerText: [f]).rows(for: files)
        #expect(text.contains(.hunkHeader(file: f, hunk: 0)))

        // A commit the checkout never fetched, and paths that are not checkouts.
        let unknown = try #require(ObjectID(hex: String(repeating: "1", count: 40)))
        #expect(try await b.submoduleLog(path: s, from: c[0], to: unknown, limit: 50) == .missingCommits)
        try FileManager.default.createDirectory(at: fx.top.file("empty"), withIntermediateDirectories: true)
        #expect(try await b.submoduleLog(path: GitPath("empty"), from: c[0], to: c[2], limit: 50) == .notCheckedOut)
        #expect(try await b.submoduleLog(path: GitPath("../sub"), from: c[0], to: c[2], limit: 50) == .notCheckedOut)
        try FileManager.default.createSymbolicLink(atPath: fx.top.file("link").path, withDestinationPath: "s")
        #expect(try await b.submoduleLog(path: GitPath("link"), from: c[0], to: c[2], limit: 50) == .notCheckedOut)
    }

    @Test func workingTreeSubmoduleChange() async throws {
        let fx = try Self.fixture()
        try fx.top.commit("add submodule")
        try fx.checkout(fx.c[1])
        let b = try await backend(fx.top)
        let unstaged = try await b.collect(b.worktreeDiff(staged: false, options: DiffOptions()))
        let link = try #require(unstaged.first { $0.newPath == GitPath("s") })
        let change = try #require(link.submoduleChange)
        #expect(change.old == ObjectID(hex: fx.c[2]) && change.new == ObjectID(hex: fx.c[1]))
        #expect(!change.dirty)

        try fx.top.write("s/f.txt", "edited\n")
        let dirty = try await b.collect(b.worktreeDiff(staged: false, options: DiffOptions()))
        #expect(try #require(dirty.first { $0.newPath == GitPath("s") }?.submoduleChange).dirty)
    }
}
