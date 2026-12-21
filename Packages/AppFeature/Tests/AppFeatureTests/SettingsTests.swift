import DiffCore
import Foundation
import GitKit
@testable import AppFeature
import ReviewStore
import Testing
import TestSupport

/// M2-16: the settings window's values, US-16 whitespace, automatic status, restore and the
/// export template.
@MainActor
@Suite(.serialized)
struct SettingsTests {
    @Test func defaultsAndClamping() throws {
        let env = try AppEnvironment()
        let plain = AppSettings(env.defaults)
        #expect(plain.contextLines == 3 && plain.tabWidth == 4 && plain.theme == "system")
        #expect(plain.restoreLastSession && plain.showWhitespaceChanges && !plain.autoStatus)
        #expect(plain.diffOptions.ignoreWhitespace == false && plain.diffOptions.context == 3)

        env.defaults.set(99, forKey: SettingsKey.contextLines)
        env.defaults.set(0, forKey: SettingsKey.tabWidth)
        env.defaults.set("purple", forKey: SettingsKey.theme)
        env.defaults.set("nope", forKey: SettingsKey.diffAlgorithm)
        env.defaults.set(500, forKey: SettingsKey.renameThreshold)
        env.defaults.set(false, forKey: SettingsKey.showWhitespaceChanges)
        let s = AppSettings(env.defaults)
        #expect(s.contextLines == 20 && s.tabWidth == 1 && s.theme == "system")
        #expect(s.diffAlgorithm == .histogram && s.renameThreshold == 100)
        #expect(s.diffOptions.ignoreWhitespace)

        AppSettings.migrate(env.defaults)
        #expect(env.defaults.integer(forKey: SettingsKey.version) == AppSettings.currentVersion)
    }

    /// US-16: with "显示空白差异" off, a whitespace-only change shows no changed lines.
    @Test func testUS16_whitespaceOnlyChangeHiddenWhenTurnedOff() async throws {
        let repo = try TestRepo()
        try repo.write("space.txt", "let x = 1\n"); try repo.write("real.txt", "old\n")
        try repo.commit("One")
        try repo.write("space.txt", "let  x  =  1\n"); try repo.write("real.txt", "new\n")
        try repo.commit("Two")

        let launch = try Launch(env: try AppEnvironment())
        var review = try await launch.open(repo.url)
        let shown = try UserStoryTests.index(review, path: "space.txt")
        #expect(!review.files[shown].hunks.isEmpty)

        launch.env.defaults.set(false, forKey: SettingsKey.showWhitespaceChanges)
        await launch.model.settingsChanged()
        review = try await launch.selected()
        let hidden = review.files.indices.first { review.path($0) == "space.txt" }
        #expect(hidden.map { review.files[$0].hunks.isEmpty } ?? true)
        let real = try UserStoryTests.index(review, path: "real.txt")
        #expect(!review.files[real].hunks.isEmpty)
    }

    /// The state chart's automatic moves happen only when "自动状态" is on.
    @Test func automaticStatusFollowsTheStateChart() async throws {
        let repo = try TestRepo()
        try repo.write("a.txt", lines: 1...10); try repo.commit("One")
        try repo.write("a.txt", (1...10).map { $0 == 5 ? "five\n" : "line \($0)\n" }.joined()); try repo.commit("Two")

        let off = try Launch(env: try AppEnvironment())
        var review = try await off.open(repo.url)
        await review.handle(.toggleViewed(file: 0))
        #expect(review.status == .unreviewed)

        let env = try AppEnvironment()
        env.defaults.set(true, forKey: SettingsKey.autoStatus)
        let on = try Launch(env: env)
        review = try await on.open(repo.url)
        await review.handle(.toggleViewed(file: 0))
        #expect(review.status == .inProgress)
        try await ExportImportTests.comment(review, file: 0, line: 5, "Why five?")
        #expect(review.status == .changesRequested)
        let id = try #require(review.threads.first?.id)
        await review.setResolved(true, thread: id)
        #expect(review.status == .approved)
    }

    /// "设置 > 数据 > 从备份恢复", then deleting everything.
    @Test func restoreFromBackupAndDeleteAll() async throws {
        let repo = try TestRepo()
        try repo.write("a.txt", lines: 1...10); try repo.commit("One")
        try repo.write("a.txt", (1...10).map { $0 == 5 ? "five\n" : "line \($0)\n" }.joined()); try repo.commit("Two")

        let launch = try Launch(env: try AppEnvironment())
        var review = try await launch.open(repo.url)
        try await ExportImportTests.comment(review, file: 0, line: 5, "Kept")
        _ = try await launch.model.store?.dailyBackup()
        try await ExportImportTests.comment(review, file: 0, line: 6, "Lost")
        #expect(review.threads.count == 2)

        let backup = try #require(launch.model.backups().first { $0.kind == .daily })
        #expect(backup.comments == 1)
        await launch.model.restore(backup)
        #expect(launch.model.errorMessage == nil)
        #expect(launch.model.notice != nil)
        review = try await launch.selected()
        #expect(review.threads.count == 1)
        #expect(launch.model.backups().contains { $0.kind == .replaced })

        await launch.model.deleteAllReviewData()
        #expect(launch.model.errorMessage == nil)
        review = try await launch.selected()
        #expect(review.threads.isEmpty)
    }

    /// A template saved in Settings is used for Markdown export.
    @Test func exportUsesTheSavedTemplate() async throws {
        let repo = try TestRepo()
        try repo.write("a.txt", lines: 1...10); try repo.commit("One")
        try repo.write("a.txt", (1...10).map { $0 == 5 ? "five\n" : "line \($0)\n" }.joined()); try repo.commit("Two")

        let launch = try Launch(env: try AppEnvironment())
        _ = try await launch.open(repo.url)
        var t = RepositoryModel.defaultMarkdownTemplate()
        t.document = "# Custom export of {{repository}}\n"
        AppSettings.setExportTemplate(t, launch.env.defaults)
        let md = try await launch.model.exportCurrent(.markdown)
        #expect(String(decoding: md.data, as: UTF8.self).hasPrefix("# Custom export of "))

        AppSettings.setExportTemplate(nil, launch.env.defaults)
        #expect(AppSettings.exportTemplate(launch.env.defaults) == nil)
    }
}

/// M3-08: the tables generated from the String Catalog are in the bundle with both languages.
struct StringCatalogTests {
    @Test func bothLanguagesAreBuilt() {
        let names = stringsBundle().localizations
        #expect(names.contains { $0.caseInsensitiveCompare("zh-Hans") == .orderedSame })
        // A Mac set to Simplified Chinese gets the Chinese table, whatever case SwiftPM used.
        let chosen = Bundle.preferredLocalizations(from: names, forPreferences: ["zh-Hans-CN", "en"]).first
        #expect(chosen?.lowercased() == "zh-hans")
        #expect(localizedText("Cancel", in: "zh-Hans") == "取消")
        #expect(localizedText("%d files", in: "zh-Hans").map { String(format: $0, 3) } == "3 个文件")
    }
}
