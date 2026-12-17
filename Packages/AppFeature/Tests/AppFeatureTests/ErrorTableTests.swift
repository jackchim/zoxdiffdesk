import DiffCore
@testable import DiffUI
import Foundation
import GitKit
@testable import AppFeature
@testable import ReviewStore
import Testing
import TestSupport

/// Counts opener calls; the first `failures` throw `error`.
private final class FailingOpener: @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0
    let error: any Error
    let failures: Int
    init(_ error: any Error, failures: Int = 1) { self.error = error; self.failures = failures }

    var count: Int { lock.lock(); defer { lock.unlock() }; return calls }
    private func next() -> Int { lock.lock(); defer { lock.unlock() }; calls += 1; return calls }

    var opener: RepositoryOpening {
        { url, decision, trust in
            if self.next() <= self.failures { throw self.error }
            return try await RepositoryOpeners.live(url, decision, trust)
        }
    }
}

/// M2-23: every row of the design plan's error table (§4.8, "出错与降级处理") at app level, with
/// its fixture. Each test checks the three principles: the failure stays local, the user is
/// told the cause and the next step, and nothing in their environment is changed.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(3)))
struct ErrorTableTests {
    private func twoCommits() throws -> TestRepo {
        let repo = try TestRepo()
        try repo.write("a.txt", "one\n"); try repo.commit("one")
        try repo.write("a.txt", "two\n"); try repo.commit("two")
        return repo
    }

    // MARK: git 未安装 / 版本过低 / 无法启动

    @Test func gitNotFoundShowsTheSetupGuideAndTryAgainOpens() async throws {
        let repo = try twoCommits()
        let env = try AppEnvironment()
        let failing = FailingOpener(GitError.notFound)
        let model = RepositoryModel(opener: failing.opener, paths: env.paths, defaults: env.defaults)
        await model.open(repo.url)
        #expect(model.problem?.code == "git.notFound")
        #expect(model.problem?.actions.contains(.gitSetupGuide) == true)
        #expect(model.gitSetupShown)
        #expect(model.repository == nil)
        #expect(model.recents.items.isEmpty)
        await model.retry()
        #expect(failing.count == 2)
        #expect(model.problem == nil && !model.gitSetupShown)
        #expect(model.repository != nil)
        #expect(model.commits.map(\.subject) == ["two", "one"])
    }

    @Test func choosingAGitSavesItAndOpensAgain() async throws {
        let repo = try twoCommits()
        let env = try AppEnvironment()
        let failing = FailingOpener(GitError.versionTooOld(found: GitVersion(2, 20, 0), required: GitVersion.minimum))
        let model = RepositoryModel(opener: failing.opener, paths: env.paths, defaults: env.defaults)
        await model.open(repo.url)
        #expect(model.problem?.code == "git.versionTooOld")
        #expect(model.problem?.title.contains("2.20.0") == true)
        #expect(model.gitSetupShown)
        await model.useGit(at: URL(fileURLWithPath: repo.git))
        #expect(env.defaults.string(forKey: SettingsKey.gitPath) == repo.git)
        #expect(model.repository != nil)
    }

    @Test func gitThatCannotStartIsAGitSetupProblem() {
        let p = ProblemGuide.problem(for: GitError.launchFailed("exec format error"), url: nil)
        #expect(p.code == "git.launchFailed" && p.isGitSetup)
        #expect(p.details.contains("exec format error"))
    }

    // MARK: 不是仓库

    @Test func notARepositoryLeavesTheRecentListAlone() async throws {
        let env = try AppEnvironment()
        let folder = env.directory.appendingPathComponent("plain", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let model = RepositoryModel(paths: env.paths, defaults: env.defaults)
        await model.open(folder)
        #expect(model.problem?.code == "git.notARepository")
        #expect(model.errorMessage?.contains("plain") == true)
        #expect(model.repository == nil && model.url == nil)
        #expect(model.recents.items.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent(".git").path))
    }

    // MARK: 浅克隆

    @Test func shallowBoundaryIsMarkedAndShownAsRoot() async throws {
        let repo = try TestRepo()
        try repo.write("a.txt", "1\n"); try repo.commit("one")
        try repo.write("a.txt", "2\n"); try repo.write("b.txt", "b\n"); try repo.commit("two")
        try repo.write("a.txt", "3\n"); try repo.commit("three")
        let shallow = try repo.clone(as: "shallow", extra: ["--depth", "2"])
        let launch = try Launch(env: try AppEnvironment())
        let head = try await launch.open(shallow)
        #expect(!head.isShallowBoundary)
        #expect(launch.model.commits.map(\.subject) == ["three", "two"])
        let edge = try await launch.select("two")
        #expect(edge.isShallowBoundary)
        #expect(edge.diffFiles.map { $0.raw?.status } == [.added, .added])
    }

    // MARK: 部分克隆缺少对象

    @Test func partialCloneShowsTheFilesItCanRead() async throws {
        let repo = try TestRepo()
        try repo.run(["config", "uploadpack.allowFilter", "true"])
        try repo.write("a.txt", "old a\n"); try repo.write("b.txt", "b\n"); try repo.commit("one")
        try repo.write("a.txt", "new a\n"); try repo.write("c.txt", "c\n"); try repo.commit("two")
        let partial = try repo.clone(as: "partial", extra: ["--filter=blob:none"])
        let launch = try Launch(env: try AppEnvironment())
        let review = try await launch.open(partial)
        #expect(review.errorMessage == nil)
        #expect(review.unreadableFiles.map(\.path) == ["a.txt"])
        #expect(review.unreadableFiles.first?.problem.code == "git.missingObject")
        #expect(review.diffFiles.compactMap { $0.raw?.newPath.description } == ["c.txt"])
        #expect(launch.counter.count("changedPaths") == 1)
        // Nothing was fetched: the old blob is still missing.
        let old = try repo.output(["rev-parse", "HEAD~1:a.txt"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let check = try TestRepo.exec(repo.git, ["-c", "protocol.allow=never", "cat-file", "-e", old], cwd: partial, env: ["GIT_NO_LAZY_FETCH": "1"])
        #expect(check.0 != 0)
    }

    // MARK: 对象或仓库损坏

    @Test func damagedObjectFailsOnlyItsFile() async throws {
        let repo = try TestRepo()
        try repo.write("a.txt", "a\n"); try repo.commit("one")
        try repo.write("a.txt", "a2\n"); try repo.write("b.txt", "only in two\n"); try repo.commit("two")
        // Changed again, so git can't read the damaged version from the working tree instead.
        try repo.write("b.txt", "three\n"); try repo.commit("three")
        let blob = try repo.output(["rev-parse", "HEAD~1:b.txt"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let file = repo.url.appendingPathComponent(".git/objects/\(blob.prefix(2))/\(blob.dropFirst(2))")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        try Data("this is not a zlib stream".utf8).write(to: file)

        let launch = try Launch(env: try AppEnvironment())
        _ = try await launch.open(repo.url)
        let two = try await launch.select("two")
        #expect(two.unreadableFiles.map(\.path) == ["b.txt"])
        #expect(two.unreadableFiles.first?.problem.code == "git.corrupt")
        #expect(two.diffFiles.compactMap { $0.raw?.newPath.description } == ["a.txt"])
        // The other commit is not affected.
        let one = try await launch.select("one")
        #expect(one.unreadableFiles.isEmpty && one.diffFiles.count == 1)
    }

    // MARK: 权限不足

    @Test func unreadableFolderSaysSo() async throws {
        let repo = try twoCommits()
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: repo.url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: repo.url.path) }
        let env = try AppEnvironment()
        let model = RepositoryModel(paths: env.paths, defaults: env.defaults)
        await model.open(repo.url)
        #expect(model.problem?.code == "fs.permissionDenied")
        #expect(model.repository == nil)
        let attrs = try FileManager.default.attributesOfItem(atPath: repo.url.path)
        #expect((attrs[.posixPermissions] as? Int) == 0)
    }

    @Test func privacyProtectedFoldersAreRecognised() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        #expect(AccessDenied.isPrivacyProtected(home.appendingPathComponent("Documents/project")))
        #expect(AccessDenied.isPrivacyProtected(URL(fileURLWithPath: "/Volumes/USB/repo")))
        #expect(!AccessDenied.isPrivacyProtected(home.appendingPathComponent("src/project")))
        let p = ProblemGuide.problem(for: AccessDenied(path: "/Volumes/USB/repo", protectedByPrivacy: true), url: nil)
        #expect(p.actions.contains(.privacySettings) && p.actions.contains(.retry))
    }

    // MARK: 仓库被移动或删除

    @Test func movedRepositoryClosesAndCanBeLocated() async throws {
        let repo = try twoCommits()
        let launch = try Launch(env: try AppEnvironment())
        let model = launch.model
        let review = try await launch.open(repo.url)
        await review.handle(.comment(file: 0, side: .new, lines: 1...1))
        let draft = try #require(review.drafts.keys.first)
        review.drafts[draft]?.text = "kept"
        await review.submitDraft(draft)
        let item = try #require(model.recents.items.first)
        let identity = item.identity
        let old = URL(fileURLWithPath: item.path, isDirectory: true)
        let moved = old.deletingLastPathComponent().appendingPathComponent("moved", isDirectory: true)
        try FileManager.default.moveItem(at: old, to: moved)

        await model.repositoryChanged([])
        #expect(model.repository == nil && model.review == nil && model.commits.isEmpty)
        #expect(model.problem?.code == "repo.moved")
        #expect(model.problem?.actions.contains(.relocate(identity: identity)) == true)
        #expect(!model.isAvailable(item))

        // Opening it from the recent list explains the same thing.
        model.dismissError()
        await model.open(old)
        #expect(model.problem?.code == "repo.moved")
        #expect(model.problem?.actions.contains(.removeFromRecents(identity: identity)) == true)

        await model.relocate(identity: identity, to: moved)
        #expect(model.problem == nil && model.notice == nil)
        #expect(model.repository?.identity == identity)
        let again = try await launch.selected()
        #expect(again.threads.count == 1)
    }

    @Test func forgettingARecentRepository() async throws {
        let repo = try twoCommits()
        let launch = try Launch(env: try AppEnvironment())
        _ = try await launch.open(repo.url)
        let item = try #require(launch.model.recents.items.first)
        launch.model.forget(identity: item.identity)
        #expect(launch.model.recents.items.isEmpty)
    }

    // MARK: 超大文件或超长行

    @Test func veryLongLinesAreCutForDisplayOnly() async throws {
        let repo = try TestRepo()
        try repo.write("min.js", "x\n"); try repo.commit("one")
        let long = String(repeating: "abcdefghij", count: 1_000)   // 10 000 characters
        try repo.write("min.js", long + "\n"); try repo.commit("two")
        let launch = try Launch(env: try AppEnvironment())
        let review = try await launch.open(repo.url)
        #expect(review.diffFiles.count == 1)
        let (shown, hidden) = LineText.truncated(long)
        #expect(shown.count == LineText.maxDisplayedCharacters && hidden == 9_000)
    }

    // MARK: git 卡住

    @Test func gitThatHangsCanBeTriedAgain() async throws {
        let repo = try twoCommits()
        let env = try AppEnvironment()
        let failing = FailingOpener(GitError.timedOut(seconds: 30))
        let model = RepositoryModel(opener: failing.opener, paths: env.paths, defaults: env.defaults)
        await model.open(repo.url)
        #expect(model.problem?.code == "git.timedOut")
        #expect(model.errorMessage?.contains("30") == true)
        #expect(!model.gitSetupShown)
        await model.retry()
        #expect(model.repository != nil && model.problem == nil)
    }

    @Test func indexLockIsExplainedAndNeverRemoved() {
        let gitDir = URL(fileURLWithPath: "/tmp/r/.git")
        let p = ProblemGuide.problem(for: GitError.indexLocked, url: nil, gitDir: gitDir)
        #expect(p.code == "git.indexLocked")
        #expect(p.actions == [.retry, .showInFinder(gitDir.appendingPathComponent("index.lock"))])
    }

    // MARK: 数据库忙或磁盘已满

    @Test func fullDiskKeepsTheCommentAndSavesItLater() async throws {
        let repo = try twoCommits()
        let env = try AppEnvironment()
        let store = try ReviewStore(url: env.paths.reviewDatabase)
        let model = RepositoryModel(store: store, paths: env.paths, defaults: env.defaults)
        await model.open(repo.url)
        let review = try #require(model.review)
        await review.loaded()
        let saved = CommitReview.saveRetryInterval
        CommitReview.saveRetryInterval = .milliseconds(100)
        defer { CommitReview.saveRetryInterval = saved }

        try await store.limitPages(0)
        await review.handle(.comment(file: 0, side: .new, lines: 1...1))
        let draft = try #require(review.drafts.keys.first)
        let body = String(repeating: "a long comment ", count: 20_000)
        review.drafts[draft]?.text = body
        await review.submitDraft(draft)
        #expect(review.saveProblem?.code == "store.full")
        #expect(review.drafts[draft]?.text == body)
        #expect(review.threads.isEmpty)
        #expect(model.repository != nil && model.problem == nil)   // the rest of the window goes on

        try await store.limitPages(nil)
        for _ in 0..<50 where review.saveProblem != nil { try await Task.sleep(for: .milliseconds(100)) }
        #expect(review.saveProblem == nil)
        #expect(review.drafts[draft] == nil)
        #expect(review.threads.count == 1)
    }

    @Test func storeFailuresHaveTheirOwnWording() {
        #expect(ProblemGuide.problem(for: StoreFailure.busy).actions == [.retry])
        #expect(ProblemGuide.problem(for: StoreFailure.readOnly).actions == [.restoreBackup])
        #expect(ProblemGuide.problem(for: StoreFailure.full).code == "store.full")
    }

    // MARK: 数据库损坏

    @Test func damagedDatabaseOpensReadOnly() async throws {
        let env = try AppEnvironment()
        try Data(repeating: 0x78, count: 8192).write(to: env.paths.reviewDatabase)
        let (_, condition) = RepositoryModel.openStore(env.paths.reviewDatabase)
        #expect(condition == .damaged)
        let model = RepositoryModel(paths: env.paths, defaults: env.defaults)
        model.databaseOpened(condition)
        #expect(model.problem?.code == "store.corrupt")
        #expect(model.problem?.actions == [.restoreBackup])
        #expect(model.databaseCondition == .damaged)
        // Nothing was written over the damaged file.
        #expect(try Data(contentsOf: env.paths.reviewDatabase) == Data(repeating: 0x78, count: 8192))
    }

    @Test func readOnlyDatabaseShowsReviewsAndKeepsWhatWasTyped() async throws {
        let repo = try twoCommits()
        let env = try AppEnvironment()
        do {
            let review = try await Launch(env: env).open(repo.url)
            await review.handle(.comment(file: 0, side: .new, lines: 1...1))
            let draft = try #require(review.drafts.keys.first)
            review.drafts[draft]?.text = "written before"
            await review.submitDraft(draft)
            #expect(review.threads.count == 1)
        }
        let ro = try ReviewStore(readOnly: env.paths.reviewDatabase)
        let model = RepositoryModel(store: ro, paths: env.paths, defaults: env.defaults)
        await model.open(repo.url)
        let review = try #require(model.review)
        await review.loaded()
        #expect(review.threads.count == 1)
        await review.handle(.comment(file: 0, side: .new, lines: 1...1))
        let draft = try #require(review.drafts.keys.first { review.drafts[$0]?.text.isEmpty == true })
        review.drafts[draft]?.text = "not lost"
        await review.submitDraft(draft)
        #expect(review.drafts[draft]?.text == "not lost")
        #expect(review.saveProblem?.code == "store.readOnly")
        #expect(review.threads.count == 1)
    }

    @Test func readOnlyDatabaseThatNeverSawTheRepository() async throws {
        let repo = try twoCommits()
        let env = try AppEnvironment()
        _ = try ReviewStore(url: env.paths.reviewDatabase)
        let model = RepositoryModel(store: try ReviewStore(readOnly: env.paths.reviewDatabase),
                                    paths: env.paths, defaults: env.defaults)
        await model.open(repo.url)
        let review = try #require(model.review)
        await review.loaded()
        #expect(review.errorMessage == nil)
        await review.handle(.comment(file: 0, side: .new, lines: 1...1))
        let draft = try #require(review.drafts.keys.first)
        review.drafts[draft]?.text = "kept"
        await review.submitDraft(draft)
        #expect(review.drafts[draft]?.text == "kept")
        #expect(review.saveProblem?.code == "store.readOnly")
    }
}
