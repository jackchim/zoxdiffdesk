import Foundation
import Testing
@testable import GitKit
import TestSupport

/// Contract C1: `FakeGitBackend` captured from a real repository answers every `GitBackend`
/// call exactly as `CLIGitBackend` does, so UI work against fixtures carries over.
@Suite(.timeLimit(.minutes(2)))
struct ContractTests {
    static func makeRepo() throws -> TestRepo {
        let repo = try TestRepo(name: "contract")
        try repo.write("src/a.swift", "let a = 1\n")
        try repo.write("README.md", "# Demo\n")
        try repo.commit("Initial")
        try repo.write("src/a.swift", "let a = 2\nlet b = 3\n")
        try repo.commit("Change a")
        try repo.move("README.md", to: "docs/README.md")
        try repo.write("img.bin", data: Data([0, 1, 2, 0, 255]))
        try repo.commit("Move readme, add binary")
        try repo.run(["tag", "v1"])
        try repo.write("src/b.swift", "struct B {}\n")
        try repo.commit("Add b")
        try repo.write("src/b.swift", "struct B { var x = 0 }\n")   // unstaged change
        return repo
    }

    @Test func fakeMatchesCLI() async throws {
        let repo = try Self.makeRepo()
        let real = try await backend(repo)
        let fake = try await FakeGitBackend.capture(real, revs: ["HEAD"])

        #expect(try await fake.repositoryInfo() == real.repositoryInfo())
        #expect(try await fake.refs() == real.refs())
        for rev in ["HEAD", "v1"] {
            #expect(try await fake.resolve(rev) == real.resolve(rev))
        }
        let head = try await real.resolve("HEAD")
        #expect(try await fake.resolve(String(head.hex.prefix(8))) == head)

        for (paths, skip, limit) in [([String](), 0, 100), ([], 1, 2), (["src"], 0, 100), (["docs/README.md"], 0, 100)] {
            let a = try await fake.log(["HEAD"], paths: paths, skip: skip, limit: limit)
            let b = try await real.log(["HEAD"], paths: paths, skip: skip, limit: limit)
            #expect(a == b, "log paths=\(paths) skip=\(skip) limit=\(limit)")
        }
        for c in try await real.log(["HEAD"], paths: [], skip: 0, limit: 100) {
            let p = c.parents.first
            let a = try await real.collect(fake.diff(from: p, to: c.oid, options: DiffOptions()))
            let b = try await real.collect(real.diff(from: p, to: c.oid, options: DiffOptions()))
            #expect(a == b, "diff \(c.subject)")
            for f in b {
                guard let hex = f.raw?.newOID, let oid = ObjectID(hex: hex), !oid.isZero else { continue }
                #expect(try await fake.blob(oid) == real.blob(oid))
            }
        }
        for staged in [false, true] {
            let a = try await real.collect(fake.worktreeDiff(staged: staged, options: DiffOptions()))
            let b = try await real.collect(real.worktreeDiff(staged: staged, options: DiffOptions()))
            #expect(a == b)
        }
    }

    @Test func errorsMatchTheContract() async throws {
        let repo = try Self.makeRepo()
        let real = try await backend(repo)
        let fake = try await FakeGitBackend.capture(real)
        let missing = try #require(ObjectID(hex: String(repeating: "ab", count: 20)))
        for b in [real as any GitBackend, fake] {
            await #expect(throws: GitError.self) { try await b.resolve("no-such-branch") }
            do { _ = try await b.blob(missing); Issue.record("expected missingObject") } catch let e as GitError {
                if case .missingObject = e {} else { Issue.record("\(type(of: b)): \(e)") }
            }
        }
    }

    @Test func builderMakesALinearHistory() async throws {
        var b = FakeRepositoryBuilder()
        let first = try b.commit("One", patch: "diff --git a/x b/x\nnew file mode 100644\n--- /dev/null\n+++ b/x\n@@ -0,0 +1 @@\n+x\n")
        let second = try b.commit("Two", patch: "diff --git a/x b/x\n--- a/x\n+++ b/x\n@@ -1 +1 @@\n-x\n+y\n")
        b.tag("v0", at: first)
        let fake = b.build()
        let log = try await fake.log(["HEAD"], paths: [], skip: 0, limit: 10)
        #expect(log.map(\.subject) == ["Two", "One"])
        #expect(log[0].parents == [first])
        #expect(try await fake.resolve("v0") == first)
        #expect(try await fake.resolve("main") == second)
        var lines = 0
        for try await f in fake.diff(from: first, to: second, options: DiffOptions()) { lines += f.hunks[0].lines.count }
        #expect(lines == 2)
    }
}
