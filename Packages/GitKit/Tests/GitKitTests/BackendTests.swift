import Foundation
import Testing
@testable import GitKit
import TestSupport

func locateGit() async throws -> GitExecutable { try await GitLocator().locate() }

func backend(_ repo: TestRepo, overrides: [String] = []) async throws -> CLIGitBackend {
    CLIGitBackend(git: try await locateGit(), repo: repo.url, configOverrides: overrides)
}

/// M0-02 / M0-03: the CLI backend reads history and diffs from real repositories.
@Suite(.timeLimit(.minutes(2)))
struct BackendTests {
    @Test func renameWithEdit() async throws {     // design plan §10.3 example
        let repo = try TestRepo()
        try repo.write("src/a.c", lines: 1...100)
        try repo.commit("init")
        try repo.move("src/a.c", to: "src/b.c")
        var text = (1...100).map { "line \($0)\n" }
        text[41] = "int x = 1;\n"
        try repo.write("src/b.c", text.joined())
        let c = try #require(ObjectID(hex: try repo.commit("rename")))

        let b = try await backend(repo)
        let parent = try #require(try await b.log(["HEAD"], paths: [], skip: 0, limit: 1).first?.parents.first)
        let files = try await b.collect(b.diff(from: parent, to: c, options: DiffOptions()))
        let file = try #require(files.first)
        #expect(files.count == 1)
        guard case .renamed(let score)? = file.status else { Issue.record("not a rename: \(String(describing: file.status))"); return }
        #expect(score >= 90)
        #expect(file.oldPath == GitPath("src/a.c") && file.newPath == GitPath("src/b.c"))
        #expect(file.additions == 1 && file.deletions == 1)
        #expect(file.hunks[0].lines.first { $0.kind == .deletion }?.oldNumber == 42)
    }

    @Test func rootCommitAndUnicodePaths() async throws {
        let repo = try TestRepo()
        try repo.write("文档/说明 1.md", "# 标题\n")
        let c = try #require(ObjectID(hex: try repo.commit("根提交")))
        let b = try await backend(repo)
        let files = try await b.collect(b.diff(from: nil, to: c, options: DiffOptions()))
        #expect(files.count == 1)
        #expect(files[0].newPath?.utf8String == "文档/说明 1.md")
        #expect(files[0].status == .added)
        let log = try await b.log([], paths: [], skip: 0, limit: 10)
        #expect(log.count == 1 && log[0].subject == "根提交" && log[0].parents.isEmpty)
    }

    @Test func logFieldsSurviveSeparatorsInMessages() async throws {
        let repo = try TestRepo()
        try repo.write("a", "1\n"); try repo.commit("first")
        try repo.write("a", "2\n")
        try repo.commit("subject | with %x1f-ish text\n\nbody line 1\n\nbody line 2")
        let b = try await backend(repo)
        let log = try await b.log(["HEAD"], paths: [], skip: 0, limit: 10)
        #expect(log.count == 2)
        #expect(log[0].subject == "subject | with %x1f-ish text")
        #expect(log[0].body == "body line 1\n\nbody line 2")
        #expect(log[0].parents == [log[1].oid])
        #expect(log[0].authorEmail == "test@example.invalid")
        let paged = try await b.log(["HEAD"], paths: [], skip: 1, limit: 10)
        #expect(paged.map(\.oid) == [log[1].oid])
    }

    /// The log streams in git's default order: no ordering option that makes git walk the whole
    /// history first, and pages of a merged history join up with no gaps or repeats.
    @Test func logPagesStreamInDefaultOrder() async throws {
        let args = CLIGitBackend.logArguments(["HEAD"], paths: [], skip: 0, limit: 200)
        #expect(!args.contains("--topo-order") && !args.contains("--date-order"))

        let repo = try TestRepo()
        try repo.write("a", "0\n"); try repo.commit("base")
        try repo.run(["checkout", "-q", "-b", "side"])
        try repo.write("b", "1\n"); try repo.commit("side 1")
        try repo.run(["checkout", "-q", "-"])
        try repo.write("a", "1\n"); try repo.commit("main 1")
        try repo.run(["checkout", "-q", "side"])
        try repo.write("b", "2\n"); try repo.commit("side 2")
        try repo.run(["checkout", "-q", "-"])
        try repo.write("a", "2\n"); try repo.commit("main 2")
        try repo.run(["merge", "-q", "--no-ff", "-m", "merge side", "side"],
                     env: ["GIT_AUTHOR_DATE": "1700009000 +0000", "GIT_COMMITTER_DATE": "1700009000 +0000"])
        let b = try await backend(repo)
        let all = try await b.log(["HEAD"], paths: [], skip: 0, limit: 100)
        #expect(all.count == 6)
        #expect(all.first?.subject == "merge side" && all.last?.subject == "base")
        var paged: [Commit] = []
        for skip in stride(from: 0, to: all.count, by: 2) {
            paged += try await b.log(["HEAD"], paths: [], skip: skip, limit: 2)
        }
        #expect(paged.map(\.oid) == all.map(\.oid))
    }

    @Test func refsResolveAndBlob() async throws {
        let repo = try TestRepo()
        try repo.write("f.txt", "hello\n")
        let c = try repo.commit("c")
        try repo.run(["tag", "-a", "v1", "-m", "tag"])
        try repo.run(["branch", "feature"])
        let b = try await backend(repo)
        let refs = try await b.refs()
        #expect(Set(refs.map(\.name)) == ["refs/heads/main", "refs/heads/feature", "refs/tags/v1"])
        let tag = try #require(refs.first { $0.name == "refs/tags/v1" })
        #expect(tag.peeled?.hex == c)
        #expect(try await b.resolve("v1").hex == c)
        #expect(try await b.resolve("feature").hex == c)
        await #expect(throws: GitError.self) { try await b.resolve("--output=/tmp/x") }

        let blobID = try #require(ObjectID(hex: try repo.output(["rev-parse", "HEAD:f.txt"]).trimmingCharacters(in: .whitespacesAndNewlines)))
        #expect(try await b.blob(blobID) == Data("hello\n".utf8))
        let missing = try #require(ObjectID(hex: String(repeating: "ab", count: 20)))
        await #expect(throws: GitError.self) { try await b.blob(missing) }
    }

    @Test func repositoryInfo() async throws {
        let repo = try TestRepo()
        try repo.write("x", "x\n"); try repo.commit("x")
        let info = try await backend(repo).repositoryInfo()
        #expect(info.topLevel.resolvingSymlinksInPath().path == repo.url.resolvingSymlinksInPath().path)
        #expect(info.gitDir.lastPathComponent == ".git")
        #expect(!info.isShallow)
        #expect(info.objectFormat == "sha1")
    }

    @Test func sha256Repository() async throws {
        let repo = try TestRepo(objectFormat: "sha256")
        try repo.write("x", "x\n")
        let c = try #require(ObjectID(hex: try repo.commit("x")))
        #expect(c.hex.count == 64)
        let b = try await backend(repo)
        let files = try await b.collect(b.diff(from: nil, to: c, options: DiffOptions()))
        #expect(files.first?.raw?.newOID.count == 64)
        #expect(try await b.repositoryInfo().objectFormat == "sha256")
    }

    @Test func worktreeDiffs() async throws {
        let repo = try TestRepo()
        try repo.write("a.txt", "one\n"); try repo.write("b.txt", "two\n")
        try repo.commit("c")
        try repo.write("a.txt", "one changed\n")
        try repo.write("b.txt", "two staged\n"); try repo.run(["add", "b.txt"])
        let b = try await backend(repo)
        let unstaged = try await b.collect(b.worktreeDiff(staged: false, options: DiffOptions()))
        let staged = try await b.collect(b.worktreeDiff(staged: true, options: DiffOptions()))
        #expect(unstaged.map { $0.newPath?.description } == ["a.txt"])
        #expect(staged.map { $0.newPath?.description } == ["b.txt"])
    }

    @Test func notARepository() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zdd-norepo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let b = CLIGitBackend(git: try await locateGit(), repo: dir)
        await #expect(throws: GitError.notARepository) { try await b.repositoryInfo() }
    }
}

/// M0-02: streaming, cancellation and timeouts.
@Suite(.timeLimit(.minutes(2)))
struct ProcessRunnerTests {
    @Test func streamsLargeOutputCompletely() async throws {
        let repo = try TestRepo()
        let big = String(repeating: "0123456789abcdef\n", count: 200_000)   // 3.4 MB
        try repo.write("big.txt", big)
        try repo.commit("big")
        let runner = ProcessRunner(git: try await locateGit().url, repo: repo.url)
        var chunks = 0, total = 0
        for try await c in runner.stream(["cat-file", "blob", "HEAD:big.txt"]) { chunks += 1; total += c.count }
        #expect(total == big.utf8.count)
        #expect(chunks > 1)
    }

    @Test func cancellingTheConsumerTerminatesGit() async throws {
        let repo = try TestRepo()
        try repo.write("a", "a\n"); try repo.commit("a")
        let runner = ProcessRunner(git: try await locateGit().url, repo: repo.url, idleTimeout: nil)
        let h = runner.start(["cat-file", "--batch"], input: .pipe)   // waits on stdin forever
        #expect(h.pid > 0)
        let consumer = Task { for try await _ in h.stdout {} }
        try await Task.sleep(for: .milliseconds(300))
        #expect(h.isRunning)
        consumer.cancel()
        for _ in 0..<100 where h.isRunning { try await Task.sleep(for: .milliseconds(50)) }
        #expect(!h.isRunning)
    }

    @Test func idleTimeoutKillsAHungCommand() async throws {
        let repo = try TestRepo()
        let runner = ProcessRunner(git: try await locateGit().url, repo: repo.url, idleTimeout: .milliseconds(500))
        let start = Date()
        await #expect(throws: GitError.timedOut(seconds: 1)) {
            _ = try await runner.run(["-c", "alias.hang=!sleep 20", "hang"])
        }
        #expect(Date().timeIntervalSince(start) < 10)
    }

    @Test func nonZeroExitIsClassified() async throws {
        let repo = try TestRepo()
        let runner = ProcessRunner(git: try await locateGit().url, repo: repo.url)
        do {
            _ = try await runner.run(["rev-parse", "--verify", "no-such-ref"])
            Issue.record("expected failure")
        } catch let e as GitError {
            guard case .failed(let s, _, _) = e else { Issue.record("unexpected \(e)"); return }
            #expect(s != 0)
        }
    }

    @Test func environmentIsAllowListed() {
        let env = ProcessRunner.sanitizedEnvironment(["PATH": "/bin", "HOME": "/h", "GIT_DIR": "/evil",
                                                      "GIT_EXTERNAL_DIFF": "x", "DYLD_INSERT_LIBRARIES": "y"])
        #expect(env["GIT_DIR"] == nil && env["GIT_EXTERNAL_DIFF"] == nil && env["DYLD_INSERT_LIBRARIES"] == nil)
        #expect(env["GIT_TERMINAL_PROMPT"] == "0" && env["GIT_OPTIONAL_LOCKS"] == "0")
        #expect(env["GIT_NO_LAZY_FETCH"] == "1" && env["LC_ALL"] == "C" && env["PATH"] == "/bin")
    }
}

struct LocatorTests {
    struct Fake: Sendable {
        var versions: [String: String]
        var clt: Bool
        var xcrun: String?
    }

    func locator(_ f: Fake, mac: Bool = true) -> GitLocator {
        GitLocator(run: { exe, args in
            if exe == "/usr/bin/xcode-select" { return (f.clt ? 0 : 2, "/Library/Developer/CommandLineTools\n") }
            if exe == "/usr/bin/xcrun" {
                if let x = f.xcrun { return (0, x + "\n") }
                return (1, "")
            }
            if args == ["--version"], let v = f.versions[exe] { return (0, v) }
            return nil
        }, isExecutable: { _ in true }, isMacOS: mac)
    }

    @Test func searchOrderAndCLTGate() async throws {
        let none = Fake(versions: [:], clt: false, xcrun: nil)
        #expect(await locator(none).candidates(customPath: "/c/git")
                == ["/c/git", "/opt/homebrew/bin/git", "/usr/local/bin/git"])
        let clt = Fake(versions: [:], clt: true, xcrun: "/Library/Developer/CommandLineTools/usr/bin/git")
        #expect(await locator(clt).candidates(customPath: nil)
                == ["/opt/homebrew/bin/git", "/usr/local/bin/git", "/Library/Developer/CommandLineTools/usr/bin/git", "/usr/bin/git"])
    }

    @Test func picksFirstNewEnough() async throws {
        let f = Fake(versions: ["/opt/homebrew/bin/git": "git version 2.29.0",
                                "/usr/local/bin/git": "git version 2.47.1"], clt: false, xcrun: nil)
        let g = try await locator(f).locate()
        #expect(g.url.path == "/usr/local/bin/git" && g.version == GitVersion(2, 47, 1))
    }

    @Test func reportsTooOldAndMissing() async {
        let old = Fake(versions: ["/opt/homebrew/bin/git": "git version 2.20.1"], clt: false, xcrun: nil)
        await #expect(throws: GitError.versionTooOld(found: GitVersion(2, 20, 1), required: .minimum)) {
            try await locator(old).locate()
        }
        await #expect(throws: GitError.notFound) {
            try await locator(Fake(versions: [:], clt: false, xcrun: nil)).locate()
        }
    }

    @Test func versionParsing() {
        #expect(GitVersion(versionOutput: "git version 2.39.3 (Apple Git-146)\n") == GitVersion(2, 39, 3))
        #expect(GitVersion(versionOutput: "git version 2.45.2.windows.1") == GitVersion(2, 45, 2))
        #expect(GitVersion(versionOutput: "git version 2.50.0-rc1") == GitVersion(2, 50, 0))
        #expect(GitVersion(versionOutput: "hg 6.0") == nil)
        #expect(GitVersion(2, 30) < GitVersion(2, 30, 1))
    }

    @Test func realGitIsFound() async throws {
        let g = try await locateGit()
        #expect(g.version >= .minimum)
    }
}

struct ErrorClassificationTests {
    @Test func stderrPatterns() {
        #expect(GitError.classify(status: 128, stderr: "fatal: detected dubious ownership in repository at '/Users/x/r'\n", arguments: [])
                == .dubiousOwnership(path: "/Users/x/r"))
        #expect(GitError.classify(status: 128, stderr: "fatal: not a git repository (or any of the parent directories): .git", arguments: [])
                == .notARepository)
        #expect(GitError.classify(status: 128, stderr: "fatal: Unable to create '/r/.git/index.lock': File exists.", arguments: [])
                == .indexLocked)
        #expect(GitError.classify(status: 128, stderr: "fatal: Not a valid object name abab", arguments: []).code == "git.missingObject")
        #expect(GitError.classify(status: 128, stderr: "error: inflate: data stream error\nfatal: loose object abc is corrupt", arguments: []).code == "git.corrupt")
    }
}
