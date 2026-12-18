import Foundation
import Testing
@testable import GitKit
import TestSupport

/// M1-09 (repository identity) and M1-25 (trust check and safe mode when opening).
@Suite(.timeLimit(.minutes(3)))
struct OpenRepositoryTests {
    @Test func sha256KnownAnswers() {
        #expect(SHA256.hex("") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        #expect(SHA256.hex("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(SHA256.hex("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq")
                == "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
        #expect(SHA256.hex(String(repeating: "a", count: 1000)).count == 64)
    }

    @Test func identitySurvivesMoveAndClone() async throws {
        let repo = try TestRepo()
        try repo.write("a", "a\n"); try repo.commit("one")
        try repo.write("a", "b\n"); try repo.commit("two")
        let clone = try repo.clone(as: "elsewhere")
        let git = try await locateGit()
        let a = try await RepositoryIdentity.compute(CLIGitBackend(git: git, repo: repo.url))
        let b = try await RepositoryIdentity.compute(CLIGitBackend(git: git, repo: clone))
        #expect(a == b)
        #expect(a.source == .rootCommits)
        #expect(a == RepositoryIdentity.fromRoots([ObjectID(hex: try repo.output(["rev-list", "--max-parents=0", "HEAD"])
            .trimmingCharacters(in: .whitespacesAndNewlines))!]))
        let other = try TestRepo()
        try other.write("x", "x\n"); try other.commit("unrelated")
        #expect(try await RepositoryIdentity.compute(CLIGitBackend(git: git, repo: other.url)) != a)
    }

    @Test func identityFallbacks() async throws {
        let git = try await locateGit()
        let empty = try TestRepo()
        #expect(try await RepositoryIdentity.compute(CLIGitBackend(git: git, repo: empty.url)).source == .path)

        let repo = try TestRepo()
        for i in 0..<3 { try repo.write("f", "\(i)\n"); try repo.commit("c\(i)") }
        let shallow = try repo.clone(as: "shallow", extra: ["--depth", "1"])
        let id = try await RepositoryIdentity.compute(CLIGitBackend(git: git, repo: shallow))
        #expect(id.source == .remoteURL)
        #expect(id.value == SHA256.hex("remote:" + repo.url.absoluteString))
    }

    @Test func cleanRepositoryOpensDirectly() async throws {
        let repo = try TestRepo()
        try repo.write("src/a.swift", "let a = 1\n"); try repo.commit("one")
        let opener = RepositoryOpener(git: try await locateGit())
        // Opening a subfolder opens the whole repository.
        guard case .opened(let o) = try await opener.open(repo.file("src")) else {
            Issue.record("expected opened"); return
        }
        #expect(o.mode == .normal && !o.trust.needsDecision)
        #expect(o.info.topLevel.resolvingSymlinksInPath().path == repo.url.resolvingSymlinksInPath().path)
        #expect(o.identity.source == .rootCommits)
        #expect(o.backend.blobPool != nil)
        let c = try await o.backend.log(["HEAD"], paths: [], skip: 0, limit: 1)
        #expect(c.first?.subject == "one")
    }

    @Test func repositoryCommandsNeedADecisionAndSafeModeRunsNothing() async throws {
        let evil = try EvilRepo()
        let opener = RepositoryOpener(git: try await locateGit())
        guard case .needsTrustDecision(let report) = try await opener.open(evil.repo.url) else {
            Issue.record("expected a trust decision"); return
        }
        #expect(Set(report.filterDrivers) == ["evil", "evilproc"])
        #expect(evil.repo.sentinels.isEmpty, "inspection ran: \(evil.repo.sentinels)")

        guard case .opened(let safe) = try await opener.open(evil.repo.url, decision: .safeMode) else {
            Issue.record("expected opened"); return
        }
        #expect(safe.mode == .safe)
        await evil.exerciseEverything(safe.backend)
        #expect(evil.repo.sentinels.isEmpty, "programs ran in safe mode: \(evil.repo.sentinels)")

        guard case .opened(let trusted) = try await opener.open(evil.repo.url, decision: .trustFilters) else {
            Issue.record("expected opened"); return
        }
        #expect(trusted.mode == .trusted)
        await evil.exerciseEverything(trusted.backend)
        #expect(Set(evil.repo.sentinels).isSubset(of: ["clean", "smudge", "process"]), "\(evil.repo.sentinels)")
    }

    @Test func sessionSafeDirectoryIsCommandLineOnly() async throws {
        let repo = try TestRepo()
        try repo.write("a", "a\n"); try repo.commit("one")
        let opener = RepositoryOpener(git: try await locateGit(), blobPoolSize: 0)
        guard case .opened(let o) = try await opener.open(repo.url, trustOwnerForSession: true) else {
            Issue.record("expected opened"); return
        }
        #expect(o.trustedOwnerForSession)
        #expect(o.backend.runner.configOverrides.contains { $0.hasPrefix("safe.directory=") })
        // Nothing was written to the repository's config.
        #expect(!(try repo.output(["config", "--list", "--local"])).contains("safe.directory"))
    }

    @Test func dubiousOwnershipIsReported() {
        let e = GitError.classify(status: 128, stderr: "fatal: detected dubious ownership in repository at '/x/y'\n",
                                  arguments: ["rev-parse"])
        guard case .dubiousOwnership(let path) = e else { Issue.record("\(e)"); return }
        #expect(path == "/x/y")
    }
}
