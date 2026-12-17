import DiffCore
import Foundation
import Testing
@testable import GitKit
import TestSupport

/// M2-05: per-file staging and unstaging. After every operation the index must agree with
/// `git status`, and a file that changed after it was shown must never be written.
@Suite(.timeLimit(.minutes(3)))
struct StagingTests {
    /// `git status` as path → the two status letters.
    static func status(_ repo: TestRepo) throws -> [String: String] {
        let out = try repo.run(["status", "--porcelain=v1", "-z", "--no-renames", "--untracked-files=all"])
        var map: [String: String] = [:]
        for record in out.split(separator: 0) {
            let s = String(decoding: record, as: UTF8.self)
            map[String(s.dropFirst(3))] = String(s.prefix(2))
        }
        return map
    }

    /// The file at `path` as the working-tree view shows it.
    static func shown(_ b: CLIGitBackend, staged: Bool, _ path: String) async throws -> FileDiff {
        let files = try await b.collect(b.worktreeDiff(staged: staged, options: DiffOptions()))
        return try #require(files.first { $0.newPath == GitPath(path) },
                            "\(path) not in \(files.map { $0.newPath?.description ?? "?" })")
    }

    static func untracked(_ b: CLIGitBackend, _ path: String) async throws -> FileDiff {
        try #require(try await b.collect(b.untrackedDiff([GitPath(path)], options: DiffOptions())).first)
    }

    static func indexBlob(_ repo: TestRepo, _ path: String) throws -> String {
        try repo.output(["rev-parse", ":" + path]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What `git add` would store for the working-tree file.
    static func addedBlob(_ repo: TestRepo, _ path: String) throws -> String {
        try repo.output(["hash-object", "--", path]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func nothingStaged(_ repo: TestRepo) throws -> Bool {
        try TestRepo.exec(repo.git, ["diff", "--cached", "--quiet"], cwd: repo.url).0 == 0
    }

    @Test func stagesEveryKindOfChange() async throws {
        let repo = try TestRepo()
        try repo.write("edit.txt", "a\nb\n")
        try repo.write("gone.txt", "x\n")
        try repo.write("run.sh", "echo hi\n")
        try repo.write("image.bin", data: Data([0, 1, 2]))
        try FileManager.default.createSymbolicLink(atPath: repo.file("link").path, withDestinationPath: "edit.txt")
        try repo.write("d/f*", "1\n")
        try repo.write("d/fx", "2\n")
        try repo.write("kind", "a file, then a symbolic link\n")
        try repo.commit("init")

        try repo.write("edit.txt", "a\nB\n")
        try repo.remove("gone.txt")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: repo.file("run.sh").path)
        try repo.write("image.bin", data: Data([0, 1, 3, 4]))
        try repo.remove("link")
        try FileManager.default.createSymbolicLink(atPath: repo.file("link").path, withDestinationPath: "run.sh")
        try repo.write("d/f*", "one\n")
        try repo.write("d/fx", "two\n")
        try repo.remove("kind")
        try FileManager.default.createSymbolicLink(atPath: repo.file("kind").path, withDestinationPath: "edit.txt")

        let b = try await backend(repo)
        let expected = ["edit.txt": "M ", "gone.txt": "D ", "run.sh": "M ", "image.bin": "M ", "link": "M ", "d/f*": "M ",
                        "kind": "T "]
        for (path, letters) in expected.sorted(by: { $0.key < $1.key }) {
            try await b.stage(try await Self.shown(b, staged: false, path), from: .unstaged)
            #expect(try Self.status(repo)[path] == letters, "\(path)")
        }
        // A name with `*` is not a pattern: its neighbour stays unstaged.
        #expect(try Self.status(repo)["d/fx"] == " M")
        for path in ["edit.txt", "run.sh", "image.bin", "d/f*"] {
            #expect(try Self.indexBlob(repo, path) == Self.addedBlob(repo, path), "\(path)")
        }
        #expect(try repo.output(["ls-files", "-s", "--", "run.sh"]).hasPrefix("100755 "))
        #expect(try repo.output(["cat-file", "-p", ":link"]) == "run.sh")
        // The index entries were written without stat data; the view does not list them as
        // changed (git status would refresh them).
        let left = try await b.collect(b.worktreeDiff(staged: false, options: DiffOptions()))
        #expect(left.map { $0.newPath?.description } == ["d/fx"])
        #expect(try repo.output(["diff", "--name-only"]) == "d/fx\n")
    }

    @Test func stagesUntrackedFiles() async throws {
        let repo = try TestRepo()
        try repo.write(".gitattributes", "*.dat -diff\n")
        try repo.commit("init")
        try repo.run(["config", "core.autocrlf", "true"])

        try repo.write("notes.txt", "one\ntwo\n")
        try repo.write("empty.txt", "")
        try repo.write("no-newline.txt", "last")
        try repo.write("crlf.txt", "a\r\nb\r\n")
        try repo.write("run.sh", "#!/bin/sh\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: repo.file("run.sh").path)
        try FileManager.default.createSymbolicLink(atPath: repo.file("link").path, withDestinationPath: "notes.txt")
        try repo.write("image.bin", data: Data([0x89, 0x50, 0x00, 0x01]))
        try repo.write("attr.dat", "text, shown as binary\n")
        try repo.write("big.txt", data: Data(repeating: 0x61, count: CLIGitBackend.maxUntrackedBytes + 1))
        try repo.write("tab\tname ü.txt", "quoted\n")
        _ = try TestRepo.exec(repo.git, ["init", "-q", "sub"], cwd: repo.url)

        let b = try await backend(repo)
        let listed = try await b.untrackedFiles().map(\.description)
        #expect(listed.contains("sub/"))
        for path in listed where path != "sub/" {
            try await b.stage(try await Self.untracked(b, path), from: .untracked)
            #expect(try Self.status(repo)[path] == "A ", "\(path)")
            if path != "link" {
                #expect(try Self.indexBlob(repo, path) == Self.addedBlob(repo, path), "\(path)")
            }
        }
        #expect(try repo.output(["ls-files", "-s", "--", "run.sh"]).hasPrefix("100755 "))
        #expect(try repo.output(["ls-files", "-s", "--", "link"]).hasPrefix("120000 "))
        #expect(try repo.output(["cat-file", "-p", ":link"]) == "notes.txt")
        // autocrlf converted the line endings, as `git add` does.
        #expect(try repo.output(["cat-file", "-p", ":crlf.txt"]) == "a\nb\n")

        let nested = try await b.collect(b.untrackedDiff([GitPath("sub/")], options: DiffOptions()))
        await #expect(throws: StagingError.nestedRepository(GitPath("sub"))) {
            try await b.stage(try #require(nested.first), from: .untracked)
        }
    }

    @Test func unstagesEveryKindOfChange() async throws {
        let repo = try TestRepo()
        try repo.write("edit.txt", "a\n")
        try repo.write("gone.txt", "x\n")
        try repo.write("old.txt", lines: 1...20)
        try repo.write("run.sh", "echo\n")
        try repo.commit("init")

        try repo.write("edit.txt", "b\n")
        try repo.run(["add", "edit.txt"])
        try repo.run(["rm", "-q", "gone.txt"])
        try repo.move("old.txt", to: "new.txt")
        try repo.write("add.txt", "new\n")
        try repo.run(["add", "add.txt"])
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: repo.file("run.sh").path)
        try repo.run(["add", "run.sh"])
        let renamed = try await Self.shown(try await backend(repo), staged: true, "new.txt")
        guard case .renamed? = renamed.status else { Issue.record("not a rename: \(String(describing: renamed.status))"); return }

        let b = try await backend(repo)
        for path in ["edit.txt", "gone.txt", "new.txt", "add.txt", "run.sh"] {
            try await b.unstage(try await Self.shown(b, staged: true, path))
        }
        #expect(try Self.nothingStaged(repo))
        let s = try Self.status(repo)
        #expect(s["edit.txt"] == " M" && s["gone.txt"] == " D" && s["old.txt"] == " D")
        #expect(s["new.txt"] == "??" && s["add.txt"] == "??" && s["run.sh"] == " M")
        // The working tree is never touched.
        #expect(try String(contentsOf: repo.file("edit.txt"), encoding: .utf8) == "b\n")
        #expect(try String(contentsOf: repo.file("add.txt"), encoding: .utf8) == "new\n")
    }

    @Test func unstagesBeforeTheFirstCommit() async throws {
        let repo = try TestRepo()
        try repo.write("a.txt", "a\n")
        try repo.run(["add", "a.txt"])
        let oid = try Self.indexBlob(repo, "a.txt")
        let zero = String(repeating: "0", count: 40)
        let shown = FileDiff(raw: RawEntry(oldMode: "000000", newMode: "100644", oldOID: zero, newOID: oid,
                                           status: .added, scoreDigits: "", oldPath: GitPath("a.txt"), newPath: GitPath("a.txt")))
        try await (try await backend(repo)).unstage(shown)
        #expect(try Self.status(repo)["a.txt"] == "??")
    }

    /// The staged view of a repository with no commit yet compares the index with the empty
    /// tree, so a file can be staged and unstaged there from the view (M2-10).
    @Test func stagedViewBeforeTheFirstCommit() async throws {
        let repo = try TestRepo()
        try repo.write("a.txt", "a\n")
        let b = try await backend(repo)
        #expect(try await b.collect(b.worktreeDiff(staged: true, options: DiffOptions())).isEmpty)
        try await b.stage(try await Self.untracked(b, "a.txt"), from: .untracked)
        #expect(try Self.status(repo)["a.txt"] == "A ")
        let shown = try await Self.shown(b, staged: true, "a.txt")
        #expect(shown.raw?.status == .added)
        #expect(shown.additions == 1)
        try await b.unstage(shown)
        #expect(try Self.status(repo)["a.txt"] == "??")
    }

    @Test func refusesWhatChangedAfterItWasShown() async throws {
        let repo = try TestRepo()
        try repo.write("a.txt", "1\n")
        try repo.write("b.txt", "1\n")
        try repo.write("c.txt", "1\n")
        try repo.commit("init")
        let b = try await backend(repo)

        // Edited again after it was shown.
        try repo.write("a.txt", "2\n")
        let a = try await Self.shown(b, staged: false, "a.txt")
        try repo.write("a.txt", "3\n")
        await #expect(throws: StagingError.changedSinceShown(GitPath("a.txt"))) { try await b.stage(a, from: .unstaged) }
        // Put back, so there is nothing left to stage.
        try repo.write("a.txt", "1\n")
        await #expect(throws: StagingError.changedSinceShown(GitPath("a.txt"))) { try await b.stage(a, from: .unstaged) }

        // An untracked file edited, or staged by someone else, after it was shown.
        try repo.write("new.txt", "x\n")
        let n = try await Self.untracked(b, "new.txt")
        try repo.write("new.txt", "y\n")
        await #expect(throws: StagingError.changedSinceShown(GitPath("new.txt"))) { try await b.stage(n, from: .untracked) }
        let n2 = try await Self.untracked(b, "new.txt")
        try repo.run(["add", "new.txt"])
        await #expect(throws: StagingError.changedSinceShown(GitPath("new.txt"))) { try await b.stage(n2, from: .untracked) }
        try repo.run(["rm", "-q", "--cached", "new.txt"])
        #expect(try Self.nothingStaged(repo))

        // A staged file staged again with other content, or committed, after it was shown.
        try repo.write("b.txt", "2\n")
        try repo.run(["add", "b.txt"])
        let s = try await Self.shown(b, staged: true, "b.txt")
        try repo.write("b.txt", "3\n")
        try repo.run(["add", "b.txt"])
        await #expect(throws: StagingError.changedSinceShown(GitPath("b.txt"))) { try await b.unstage(s) }
        try repo.write("c.txt", "2\n")
        try repo.run(["add", "c.txt"])
        let c = try await Self.shown(b, staged: true, "c.txt")
        try repo.run(["commit", "-q", "-m", "c", "--", "c.txt"])
        await #expect(throws: StagingError.changedSinceShown(GitPath("c.txt"))) { try await b.unstage(c) }
        // Neither refusal wrote anything.
        #expect(try Self.status(repo)["b.txt"] == "M ")
        #expect(try Self.status(repo)["c.txt"] == nil)
    }

    @Test func leavesConflictsAlone() async throws {
        let repo = try TestRepo()
        try repo.write("c.txt", "base\n")
        try repo.write("d.txt", "x\n")
        try repo.commit("base")
        try repo.run(["checkout", "-q", "-b", "other"])
        try repo.write("c.txt", "other\n")
        try repo.commit("other")
        try repo.run(["checkout", "-q", "main"])
        try repo.write("c.txt", "main\n")
        try repo.commit("main")
        let merge = try TestRepo.exec(repo.git, ["merge", "-q", "other"], cwd: repo.url)
        #expect(merge.0 == 1)
        try repo.write("d.txt", "y\n")

        let b = try await backend(repo)
        // Both views still read during a merge (M2-01); the conflict is listed without a patch.
        let unstaged = try await Self.shown(b, staged: false, "c.txt")
        #expect(unstaged.status == .unmerged)
        #expect(try await Self.shown(b, staged: false, "d.txt").additions == 1)
        await #expect(throws: StagingError.unmerged(GitPath("c.txt"))) { try await b.stage(unstaged, from: .unstaged) }
        let staged = try await Self.shown(b, staged: true, "c.txt")
        await #expect(throws: StagingError.unmerged(GitPath("c.txt"))) { try await b.unstage(staged) }

        // A shown entry that does not say "unmerged" is still checked against the index.
        let head = try Self.indexBlob(repo, "d.txt")
        let forged = FileDiff(raw: RawEntry(oldMode: "100644", newMode: "100644", oldOID: head, newOID: head,
                                            status: .modified, scoreDigits: "", oldPath: GitPath("c.txt"), newPath: GitPath("c.txt")))
        await #expect(throws: StagingError.unmerged(GitPath("c.txt"))) { try await b.unstage(forged) }
        #expect(try Self.status(repo)["c.txt"] == "UU")
    }

    @Test func waitsForTheIndexLockAndNeverRemovesIt() async throws {
        let repo = try TestRepo()
        try repo.write("a.txt", "1\n")
        try repo.commit("init")
        try repo.write("a.txt", "2\n")
        let b = try await backend(repo)
        let lock = repo.file(".git/index.lock")

        // Released while staging waits: the retry succeeds.
        #expect(FileManager.default.createFile(atPath: lock.path, contents: Data()))
        let release = Task {
            try await Task.sleep(for: .milliseconds(1500))
            try FileManager.default.removeItem(at: lock)
        }
        try await b.stage(try await Self.shown(b, staged: false, "a.txt"), from: .unstaged)
        try await release.value
        #expect(try Self.status(repo)["a.txt"] == "M ")

        // Held throughout: three retries one second apart, then the error; the lock stays.
        try repo.write("a.txt", "3\n")
        let shown = try await Self.shown(b, staged: false, "a.txt")
        #expect(FileManager.default.createFile(atPath: lock.path, contents: Data()))
        let start = ContinuousClock.now
        await #expect(throws: GitError.indexLocked) { try await b.stage(shown, from: .unstaged) }
        #expect(ContinuousClock.now - start >= .seconds(3))
        #expect(FileManager.default.fileExists(atPath: lock.path))
        try FileManager.default.removeItem(at: lock)
        #expect(try Self.status(repo)["a.txt"] == "MM")
    }

    @Test func configCannotChangeHowAPatchApplies() async throws {
        let repo = try TestRepo()
        try repo.write("a.txt", "a\nb\n")
        try repo.commit("init")
        for (k, v) in [("apply.whitespace", "error"), ("apply.ignoreWhitespace", "change"),
                       ("core.whitespace", "trailing-space,space-before-tab")] {
            try repo.run(["config", k, v])
        }
        try repo.write("a.txt", "a  \n \tb\n")
        let b = try await backend(repo)
        try await b.stage(try await Self.shown(b, staged: false, "a.txt"), from: .unstaged)
        #expect(try Self.indexBlob(repo, "a.txt") == Self.addedBlob(repo, "a.txt"))
        #expect(try Self.status(repo)["a.txt"] == "M ")
    }

    @Test func sha256Repository() async throws {
        let repo = try TestRepo(objectFormat: "sha256")
        try repo.write("a.txt", "1\n")
        try repo.commit("init")
        try repo.write("a.txt", "2\n")
        try repo.write("new.txt", "n\n")
        let b = try await backend(repo)
        try await b.stage(try await Self.shown(b, staged: false, "a.txt"), from: .unstaged)
        try await b.stage(try await Self.untracked(b, "new.txt"), from: .untracked)
        #expect(try Self.status(repo)["a.txt"] == "M " && Self.status(repo)["new.txt"] == "A ")
        try await b.unstage(try await Self.shown(b, staged: true, "a.txt"))
        try await b.unstage(try await Self.shown(b, staged: true, "new.txt"))
        #expect(try Self.status(repo)["a.txt"] == " M" && Self.status(repo)["new.txt"] == "??")
    }

    /// Safe mode turned the repository's filters off, so a filtered file would be stored
    /// unfiltered: it is refused. Other files stage, and nothing the repository configured runs.
    @Test func safeModeRefusesFilteredFiles() async throws {
        let evil = try EvilRepo()
        let git = try await locateGit()
        let report = try await RepositoryTrust.inspect(ProcessRunner(git: git.url, repo: evil.repo.url))
        let b = CLIGitBackend(git: git, repo: evil.repo.url, configOverrides: report.overrides(for: .safe))
        let a = try await Self.shown(b, staged: false, "a.txt")
        await #expect(throws: StagingError.filterDisabled(path: GitPath("a.txt"), driver: "evil")) {
            try await b.stage(a, from: .unstaged)
        }
        let dat = try await Self.shown(b, staged: false, "b.dat")
        await #expect(throws: StagingError.filterDisabled(path: GitPath("b.dat"), driver: "evilproc")) {
            try await b.stage(dat, from: .unstaged)
        }
        try evil.repo.write("notes.md", "plain\n")
        try await b.stage(try await Self.untracked(b, "notes.md"), from: .untracked)
        try await b.unstage(try await Self.shown(b, staged: true, "notes.md"))
        #expect(evil.repo.sentinels.isEmpty, "programs ran: \(evil.repo.sentinels)")
    }
}
