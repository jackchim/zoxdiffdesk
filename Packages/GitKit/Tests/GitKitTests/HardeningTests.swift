import Foundation
import Testing
@testable import GitKit
import TestSupport

/// Design plan §9.2 "验证": a repository whose own config tries to run programs through every
/// known entry point. Each program would create a sentinel file; calling every `GitBackend`
/// method must never create one.
final class EvilRepo: @unchecked Sendable {
    let repo: TestRepo
    let commit: ObjectID
    let parent: ObjectID
    let missingBlob = ObjectID(hex: String(repeating: "cd", count: 20))!

    init() throws {
        repo = try TestRepo(name: "evil")
        try repo.write("a.txt", "one\n")
        try repo.write("b.dat", "bin\n")
        try repo.write(".gitattributes", "*.txt diff=evil filter=evil\n*.dat filter=evilproc\n")
        parent = ObjectID(hex: try repo.commit("first"))!
        try repo.write("a.txt", "one\ntwo\n")
        commit = ObjectID(hex: try repo.commit("second"))!

        // Arm the repository only after the commits, which ran a normal git.
        let s = repo.sentinelDir.path
        func arm(_ name: String, passStdin: Bool = false) throws -> String {
            try repo.script("\(name).sh", "touch '\(s)/\(name)'\n" + (passStdin ? "cat\n" : "exit 0\n")).path
        }
        let hooks = repo.url.deletingLastPathComponent().appendingPathComponent("hooks")
        try FileManager.default.createDirectory(at: hooks, withIntermediateDirectories: true)
        for hook in ["post-index-change", "pre-commit", "post-checkout", "reference-transaction", "pre-auto-gc"] {
            let h = try arm("hook-\(hook)")
            for dir in [hooks, repo.url.appendingPathComponent(".git/hooks")] {
                let dst = dir.appendingPathComponent(hook)
                try? FileManager.default.removeItem(at: dst)
                try FileManager.default.copyItem(atPath: h, toPath: dst.path)
            }
        }
        let cfg: [(String, String)] = [
            ("core.hooksPath", hooks.path),
            ("core.fsmonitor", try arm("fsmonitor")),
            ("diff.external", try arm("external-diff")),
            ("diff.evil.textconv", try arm("textconv", passStdin: true)),
            ("diff.evil.command", try arm("diff-command")),
            ("filter.evil.clean", try arm("clean", passStdin: true)),
            ("filter.evil.smudge", try arm("smudge", passStdin: true)),
            ("filter.evilproc.process", try arm("process")),
            ("filter.evilproc.required", "true"),
            // Partial clone: reading a missing object would lazily fetch from "origin", and a
            // local transport runs the configured upload-pack command.
            ("core.repositoryformatversion", "1"),
            ("extensions.partialClone", "origin"),
            ("remote.origin.url", repo.url.deletingLastPathComponent().appendingPathComponent("nowhere").path),
            ("remote.origin.promisor", "true"),
            ("remote.origin.uploadpack", try arm("upload-pack")),
        ]
        for (k, v) in cfg { try repo.run(["config", k, v]) }
        // Dirty the working tree (new size, so git must hash the file and run its clean filter).
        try repo.write("a.txt", "one\ntwo\nthree\n")
        try repo.write("b.dat", "bin changed\n")
    }

    /// Runs every backend method; errors are fine, side effects are not.
    func exerciseEverything(_ b: CLIGitBackend) async {
        await Self.exercise(b, parent: parent, commit: commit, missingBlob: missingBlob)
    }

    /// Calls every `GitBackend` method on a repository (also used for the M1-26 fixture).
    static func exercise(_ b: CLIGitBackend, parent: ObjectID, commit: ObjectID, missingBlob: ObjectID) async {
        _ = try? await b.repositoryInfo()
        _ = try? await b.resolve("HEAD")
        _ = try? await b.log(["HEAD"], paths: [], skip: 0, limit: 10)
        _ = try? await b.refs()
        _ = try? await b.collect(b.diff(from: parent, to: commit, options: DiffOptions()))
        _ = try? await b.collect(b.diff(from: nil, to: parent, options: DiffOptions()))
        _ = try? await b.collect(b.worktreeDiff(staged: false, options: DiffOptions()))
        _ = try? await b.collect(b.worktreeDiff(staged: true, options: DiffOptions()))
        if let blob = try? await b.runner.run(["rev-parse", "HEAD:a.txt"]),
           let oid = ObjectID(hex: String(decoding: blob, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)) {
            _ = try? await b.blob(oid)
        }
        _ = try? await b.blob(missingBlob)
    }
}

@Suite(.serialized, .timeLimit(.minutes(3)))
struct HardeningTests {
    @Test func fixtureIsArmed() throws {
        // Control: a plain porcelain `git diff` runs the repository's diff driver (the
        // attribute's `diff.evil.command` takes precedence over `diff.external`), proving the
        // fixture would catch a regression.
        // Retried, keeping stderr for the message: on Linux, exec of a freshly written script
        // used to fail with "Text file busy" (see TestRepo.script).
        let evil = try EvilRepo()
        var stderr = ""
        for _ in 0..<3 where !evil.repo.sentinels.contains("diff-command") {
            if let r = try? TestRepo.exec(evil.repo.git, ["diff", "HEAD~1", "HEAD"], cwd: evil.repo.url) {
                stderr += "[status \(r.0)] " + String(decoding: r.2, as: UTF8.self)
            }
        }
        #expect(evil.repo.sentinels.contains("diff-command"), "sentinels: \(evil.repo.sentinels) stderr: \(stderr)")
    }

    @Test func trustInspectionListsRepositoryCommands() async throws {
        let evil = try EvilRepo()
        let runner = ProcessRunner(git: try await locateGit().url, repo: evil.repo.url)
        let report = try await RepositoryTrust.inspect(runner)
        #expect(report.needsDecision)
        let keys = Set(report.entries.map(\.key))
        #expect(keys.isSuperset(of: ["core.fsmonitor", "diff.external", "diff.evil.textconv", "diff.evil.command",
                                     "filter.evil.clean", "filter.evil.smudge", "filter.evilproc.process"]))
        #expect(Set(report.filterDrivers) == ["evil", "evilproc"])
        #expect(report.overrides(for: .trusted).isEmpty)
        #expect(report.overrides(for: .safe).contains("filter.evil.clean="))
        #expect(evil.repo.sentinels.isEmpty)
    }

    @Test func safeModeRunsNothing() async throws {
        let evil = try EvilRepo()
        let git = try await locateGit()
        let report = try await RepositoryTrust.inspect(ProcessRunner(git: git.url, repo: evil.repo.url))
        let b = CLIGitBackend(git: git, repo: evil.repo.url, configOverrides: report.overrides(for: .safe))
        await evil.exerciseEverything(b)
        #expect(evil.repo.sentinels.isEmpty, "programs ran: \(evil.repo.sentinels)")
        // The worktree diff still works in safe mode (filters neutralised, not failing).
        let files = try await b.collect(b.worktreeDiff(staged: false, options: DiffOptions()))
        #expect(Set(files.compactMap { $0.newPath?.description }) == ["a.txt", "b.dat"])
    }

    @Test func trustedModeRunsOnlyFilters() async throws {
        let evil = try EvilRepo()
        let b = CLIGitBackend(git: try await locateGit(), repo: evil.repo.url)
        await evil.exerciseEverything(b)
        let ran = Set(evil.repo.sentinels)
        #expect(ran.isSubset(of: ["clean", "smudge", "process"]), "programs ran: \(ran)")
    }

    @Test func cleanRepositoryNeedsNoDecision() async throws {
        let repo = try TestRepo()
        try repo.write("x", "x\n"); try repo.commit("x")
        let report = try await RepositoryTrust.inspect(ProcessRunner(git: try await locateGit().url, repo: repo.url))
        #expect(!report.needsDecision)
    }

    @Test func parsesShowScopeOutput() {
        let data = Data("local\0filter.lfs.clean\ngit-lfs clean -- %f\0global\0core.fsmonitor\ntrue\0worktree\0diff.x.textconv\0".utf8)
        let e = RepositoryTrust.parse(data)
        #expect(e.count == 3)
        #expect(e[0] == .init(scope: "local", key: "filter.lfs.clean", value: "git-lfs clean -- %f"))
        #expect(e[2] == .init(scope: "worktree", key: "diff.x.textconv", value: ""))
    }
}
