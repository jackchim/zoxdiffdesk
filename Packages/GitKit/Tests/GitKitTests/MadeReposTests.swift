import DiffCore
import Foundation
import Testing
@testable import GitKit
import TestSupport

/// The repositories written by `Tools/make-test-repos.sh` (M1-21), built once per test run.
enum MadeRepos {
    struct BuildError: Error, Sendable, CustomStringConvertible { let description: String }

    static let built: Result<URL, BuildError> = {
        do { return .success(try build()) } catch { return .failure(BuildError(description: "\(error)")) }
    }()

    static func build() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("zdd-made-\(UUID().uuidString)", isDirectory: true)
        let script = TestRepo.packageRoot().appendingPathComponent("Tools/make-test-repos.sh").path
        var env = ProcessInfo.processInfo.environment
        env["GIT"] = TestRepo.gitPath()
        let r = try BlockingProcess.run("/bin/sh", [script, dir.path], environment: env)
        guard r.status == 0 else {
            throw BuildError(description: "make-test-repos.sh exited \(r.status): \(String(decoding: r.stderr, as: UTF8.self))")
        }
        return dir
    }

    static func root() throws -> URL { try built.get() }

    /// (name, kind) pairs from MANIFEST.
    static func manifest() throws -> [(name: String, kind: String)] {
        let text = try String(contentsOf: try root().appendingPathComponent("MANIFEST"), encoding: .utf8)
        return text.split(separator: "\n").compactMap { line in
            let p = line.split(separator: " ")
            return p.count == 2 ? (String(p[0]), String(p[1])) : nil
        }
    }

    static func backend(_ name: String, overrides: [String] = []) async throws -> CLIGitBackend {
        CLIGitBackend(git: try await locateGit(), repo: try root().appendingPathComponent(name), configOverrides: overrides)
    }

    /// Every commit of a repository, oldest first.
    static func commits(_ b: CLIGitBackend) async throws -> [String] {
        let out = try await b.runner.run(["rev-list", "--all", "--reverse", "--topo-order"])
        return String(decoding: out, as: UTF8.self).split(separator: "\n").map(String.init)
    }

    /// The commit whose subject is `subject`.
    static func commit(_ b: CLIGitBackend, _ subject: String) async throws -> String {
        let out = String(decoding: try await b.runner.run(["log", "--all", "--format=%H %s"]), as: UTF8.self)
        let line = out.split(separator: "\n").first { $0.split(separator: " ", maxSplits: 1).last.map(String.init) == subject }
        return String(try #require(line, "no commit \"\(subject)\"").prefix { $0 != " " })
    }
}

/// M1-22: GitService end to end on every made repository. Expected values come from git
/// itself (`--numstat`, the raw patch), never from the implementation.
@Suite(.timeLimit(.minutes(5)))
struct MadeReposTests {
    @Test func manifestListsEveryScenario() throws {
        let names = Set(try MadeRepos.manifest().map(\.name))
        #expect(names.isSuperset(of: ["rename", "binary", "submodule", "sha256", "worktree",
                                      "nonutf8", "shapes", "merge", "large", "empty", "evil"]))
    }

    /// Every commit of every history repository: round trip, numstat, streaming, and the
    /// split-view invariant of design plan §10 (left column = old side, right = new side).
    @Test func everyCommitAgreesWithGit() async throws {
        var checked = 0
        for (name, kind) in try MadeRepos.manifest() where kind == "history" {
            let b = try await MadeRepos.backend(name)
            for c in try await MadeRepos.commits(b) {
                let files = try await DiffShapesTests.checked(b, c)
                Self.checkSplit(files, "\(name) \(c)")
                checked += 1
            }
        }
        #expect(checked >= 30)
    }

    static func checkSplit(_ files: [FileDiff], _ label: String) {
        // Every file's lines, including LFS pointers and gitlinks, which otherwise show a summary.
        let rows = DisplayRowBuilder(layout: .split, maxLinesPerFile: .max, pointerText: Set(files.indices)).rows(for: files)
        for (f, file) in files.enumerated() {
            var left: [LineRef] = [], right: [LineRef] = []
            for case let .split(rf, l, r) in rows where rf == f {
                if let l { left.append(l) }
                if let r { right.append(r) }
            }
            var old: [LineRef] = [], new: [LineRef] = []
            for (h, hunk) in file.hunks.enumerated() {
                for (i, line) in hunk.lines.enumerated() {
                    let ref = LineRef(file: f, hunk: h, line: i)
                    if line.kind != .addition { old.append(ref) }
                    if line.kind != .deletion { new.append(ref) }
                }
            }
            if !file.isBinary {
                #expect(left == old && right == new, "split columns differ: \(label) \(file.newPath?.description ?? "")")
            }
        }
    }

    @Test func renames() async throws {
        let b = try await MadeRepos.backend("rename")
        let files = try await DiffShapesTests.checked(b, try await MadeRepos.commit(b, "rename with edit"))
        let f = try DiffShapesTests.file(files, "src/b.c")
        guard case .renamed? = f.status else { Issue.record("not a rename: \(String(describing: f.status))"); return }
        #expect(f.oldPath == GitPath("src/a.c"))
        #expect(f.additions == 1 && f.deletions == 1)
        let dir = try await DiffShapesTests.checked(b, try await MadeRepos.commit(b, "directory rename"))
        #expect(dir.count == 2 && dir.allSatisfy { if case .renamed = $0.status { true } else { false } })
    }

    @Test func binaries() async throws {
        let b = try await MadeRepos.backend("binary")
        let first = try await DiffShapesTests.checked(b, try await MadeRepos.commit(b, "binaries"))
        #expect(try DiffShapesTests.file(first, "logo.bin").isBinary)
        #expect(try DiffShapesTests.file(first, "image.png").isBinary)
        let last = try await DiffShapesTests.checked(b, try await MadeRepos.commit(b, "delete binary, binary becomes text"))
        #expect(last.contains { $0.status == .deleted && $0.oldPath == GitPath("image.png") })
        #expect(try DiffShapesTests.file(last, "nul.txt").isBinary)   // the old side has a NUL
    }

    @Test func submodules() async throws {
        let b = try await MadeRepos.backend("submodule")
        let add = try await DiffShapesTests.checked(b, try await MadeRepos.commit(b, "add submodule"))
        #expect(try DiffShapesTests.file(add, "vendor/lib").raw?.newMode == "160000")
        #expect(try DiffShapesTests.file(add, ".gitmodules").status == .added)
        let bump = try await DiffShapesTests.checked(b, try await MadeRepos.commit(b, "bump submodule"))
        let sub = try DiffShapesTests.file(bump, "vendor/lib")
        #expect(sub.status == .modified && sub.additions == 1 && sub.deletions == 1)
    }

    @Test func sha256() async throws {
        let b = try await MadeRepos.backend("sha256")
        #expect(try await b.repositoryInfo().objectFormat == "sha256")
        let files = try await DiffShapesTests.checked(b, try await MadeRepos.commit(b, "rename and binary"))
        #expect(files.allSatisfy { $0.raw?.newOID.count == 64 })
        #expect(try DiffShapesTests.file(files, "b.bin").isBinary)
    }

    /// A linked worktree: staged and unstaged changes match `git diff [--cached] --numstat`.
    @Test func linkedWorktree() async throws {
        let b = try await MadeRepos.backend("worktree")
        let info = try await b.repositoryInfo()
        #expect(info.gitDir != info.commonDir)
        for staged in [false, true] {
            let files = try await b.collect(b.worktreeDiff(staged: staged, options: DiffOptions()))
            let args = ["diff", "--numstat", "-z", "--no-renames", "--no-ext-diff", "--no-textconv"] + (staged ? ["--cached"] : [])
            let git = try DiffStat.parse(try await b.runner.run(args))
            let ours = files.map { "\($0.newPath ?? $0.oldPath ?? GitPath("")) +\($0.additions) -\($0.deletions)" }.sorted()
            let theirs = git.map { "\($0.newPath) +\($0.additions ?? -1) -\($0.deletions ?? -1)" }.sorted()
            #expect(ours == theirs, "staged: \(staged)")
        }
        let unstaged = try await b.collect(b.worktreeDiff(staged: false, options: DiffOptions()))
        #expect(Set(unstaged.compactMap { ($0.newPath ?? $0.oldPath)?.description }) == ["a.txt", "b.txt", "gone.txt"])
    }

    @Test func legacyEncodings() async throws {
        let b = try await MadeRepos.backend("nonutf8")
        let files = try await DiffShapesTests.checked(b, try await MadeRepos.commit(b, "legacy encodings"))
        let gb = try DiffShapesTests.file(files, "gb18030.txt")
        let line = try #require(gb.hunks.first?.lines.first)
        let bytes = Array(gb.storage[line.textRange])
        #expect(bytes == [0xC4, 0xE3, 0xBA, 0xC3])
        #if canImport(Darwin)
        let e = TextDecoding(preferredLanguage: "zh-Hans").detect(bytes)
        #expect(TextDecoding.decode(bytes, as: e) == "你好")
        #endif
        let path = try await DiffShapesTests.checked(b, try await MadeRepos.commit(b, "non-UTF-8 path"))
        #expect(path.count == 1)
        var expected: [UInt8] = Array("na".utf8)
        expected.append(0xEF)
        expected += Array("ve-".utf8)
        expected.append(0xE9)
        expected += Array(".txt".utf8)
        #expect(path.first?.newPath?.bytes == expected)
        #expect(path.first?.newPath?.utf8String == nil)
    }

    @Test func mergesDiffAgainstTheFirstParent() async throws {
        let b = try await MadeRepos.backend("merge")
        let c = try await MadeRepos.commit(b, "clean merge")
        let files = try await DiffShapesTests.checked(b, c)
        let a = try DiffShapesTests.file(files, "a.txt")
        #expect(a.additions == 1 && a.deletions == 1)   // the topic edit, seen from main
    }

    @Test func largeFiles() async throws {
        let b = try await MadeRepos.backend("large")
        let files = try await DiffShapesTests.checked(b, try await MadeRepos.commit(b, "500 edits, 20000 added lines, one 10000-char line"))
        #expect(try DiffShapesTests.file(files, "added.txt").additions == 20_000)
        #expect(try DiffShapesTests.file(files, "big.txt").additions == 500)
        let long = try DiffShapesTests.file(files, "long-line.txt")
        #expect(long.hunks.first?.lines.first?.textRange.count == 10_000)
    }

    @Test func emptyCommits() async throws {
        let b = try await MadeRepos.backend("empty")
        #expect(try await DiffShapesTests.checked(b, try await MadeRepos.commit(b, "empty root")).isEmpty)
        #expect(try await DiffShapesTests.checked(b, try await MadeRepos.commit(b, "empty commit")).isEmpty)
    }

    /// M1-26: the made "evil" repository. Opening it needs a trust decision; in safe mode no
    /// `GitBackend` method runs any of its programs. The control at the end shows the fixture
    /// is armed: a plain porcelain `git diff` runs its diff driver.
    @Test func evilRepositoryRunsNothing() async throws {
        let root = try MadeRepos.root()
        let url = root.appendingPathComponent("evil")
        let sentinels = root.appendingPathComponent("evil.sentinels")
        func ran() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: sentinels.path)) ?? []).sorted() }
        let git = try await locateGit()
        let report = try await RepositoryTrust.inspect(ProcessRunner(git: git.url, repo: url))
        #expect(report.needsDecision)
        #expect(Set(report.entries.map(\.key)).isSuperset(of: [
            "core.fsmonitor", "diff.external", "diff.evil.textconv", "diff.evil.command",
            "filter.evil.clean", "filter.evil.smudge", "filter.evilproc.process"]))
        let b = CLIGitBackend(git: git, repo: url, configOverrides: report.overrides(for: .safe))
        let commits = try await MadeRepos.commits(b)
        let parent = try #require(ObjectID(hex: commits[0])), commit = try #require(ObjectID(hex: commits[1]))
        await EvilRepo.exercise(b, parent: parent, commit: commit, missingBlob: ObjectID(hex: String(repeating: "cd", count: 20))!)
        #expect(ran().isEmpty, "programs ran: \(ran())")

        var stderr = ""
        for _ in 0..<3 where !ran().contains("diff-command") {
            if let r = try? TestRepo.exec(TestRepo.gitPath(), ["diff", "HEAD~1", "HEAD"], cwd: url) {
                stderr += "[status \(r.0)] " + String(decoding: r.2, as: UTF8.self)
            }
        }
        #expect(ran().contains("diff-command"), "fixture not armed: \(ran()) \(stderr)")
    }
}
