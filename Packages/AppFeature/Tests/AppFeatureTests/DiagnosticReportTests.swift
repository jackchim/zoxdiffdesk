import Diagnostics
import Foundation
@testable import AppFeature
import Testing
import TestSupport

/// M2-24 acceptance: the diagnostic report has no source code, comment text, commit
/// messages, email addresses or repository paths ("脱敏检查").
@MainActor
@Suite(.serialized)
struct DiagnosticReportTests {
    @Test func reportHoldsNoContent() async throws {
        // A name no log line has by chance: "repo" alone matches the code "repo.moved".
        let repo = try TestRepo(name: "REPO-NAME-2b8e")
        try repo.write("secret.swift", "let source = \"SOURCE-LINE-7f3a\"\n")
        try repo.commit("Subject SUBJECT-91c2")
        try repo.write("secret.swift", "let source = \"SOURCE-LINE-7f3b\"\n")
        try repo.commit("Second SUBJECT-91c3")

        let env = try AppEnvironment()
        // The app log is process-wide; DiagnosticsTests points it elsewhere, in parallel.
        await TestLock.appLog.acquire()
        RepositoryModel.configureLogging(paths: env.paths, defaults: env.defaults)
        defer {
            AppLog.configure(file: nil, redactor: Redactor(home: NSHomeDirectory(), salt: ""))
            Task { await TestLock.appLog.release() }
        }
        env.defaults.set(NSHomeDirectory() + "/tools/git", forKey: SettingsKey.gitPath)
        env.defaults.set("Ann Secret-Author", forKey: PreferenceKey.authorName)
        let launch = try Launch(env: env)
        let review = try await launch.open(repo.url)
        try await ExportImportTests.comment(review, file: 0, line: 1, "COMMENT-BODY-5d1e")
        _ = try await launch.model.store?.dailyBackup()
        await launch.model.open(repo.url.appendingPathComponent("not-here"))   // an error to log

        let report = try await launch.model.makeDiagnosticReport()
        let names = report.files.map { $0.path.replacingOccurrences(of: report.folder.path + "/", with: "") }
        for name in ["system.txt", "git.txt", "settings.txt", "database.txt", "error-counts.txt", "logs/zdd.log"] {
            #expect(names.contains(name), "missing \(name)")
        }
        #expect(report.zip.map { FileManager.default.fileExists(atPath: $0.path) } == true)

        var all = ""
        for f in report.files { all += try String(contentsOf: f, encoding: .utf8) }
        for secret in ["SOURCE-LINE-7f3", "SUBJECT-91c", "COMMENT-BODY-5d1e", "test@example.invalid",
                       "Secret-Author", repo.url.path, repo.url.lastPathComponent, NSHomeDirectory() + "/"] {
            #expect(!all.contains(secret), "report contains \(secret)")
        }
        #expect(all.contains("gitExecutablePath = path#"))
        #expect(all.contains("comment: 1 rows"))
        #expect(all.contains("Last integrity check: ok at "))
        #expect(all.contains("code=ui.alert"))                         // the failed open was logged
    }
}
