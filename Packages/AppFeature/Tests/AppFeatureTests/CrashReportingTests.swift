@testable import AppFeature
import Foundation
import Testing

/// M3-12: the crash report switch. Off by default; the first crash asks once whether to turn
/// it on; with it on, each new crash offers a diagnostic report. Nothing is sent.
@MainActor
struct CrashReportingTests {
    static func saveCrash(_ env: AppEnvironment, at time: Int) throws {
        let dir = RepositoryModel.logDirectory(env.paths).appendingPathComponent("MetricKit", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: dir.appendingPathComponent("crash-\(time)-abcd1234.json"))
        // Other diagnostics (hangs) never prompt.
        try Data("{}".utf8).write(to: dir.appendingPathComponent("diagnostic-\(time + 5)-abcd1234.json"))
    }

    @Test func policy() {
        #expect(CrashReporting.prompt(reportsOn: true, askedBefore: false) == .offerReport)
        #expect(CrashReporting.prompt(reportsOn: true, askedBefore: true) == .offerReport)
        #expect(CrashReporting.prompt(reportsOn: false, askedBefore: false) == .askToTurnOn)
        #expect(CrashReporting.prompt(reportsOn: false, askedBefore: true) == nil)
    }

    @Test func offByDefaultAndNoCrashMeansNoPrompt() throws {
        let env = try AppEnvironment()
        let model = try Launch(env: env).model
        #expect(model.crashReportsOn == false)
        model.checkForCrash()
        #expect(model.crashPrompt == nil)
    }

    @Test func firstCrashAsksOnceThenEachNewCrashOffersAReport() async throws {
        let env = try AppEnvironment()
        try Self.saveCrash(env, at: 1_000)
        let first = try Launch(env: env).model
        first.checkForCrash()
        #expect(first.crashPrompt == .askToTurnOn)
        first.dismissCrashPrompt()
        #expect(first.crashReportsOn == false)

        // The same crash is not asked about again, and "Not Now" is not asked again either.
        let second = try Launch(env: env).model
        second.checkForCrash()
        #expect(second.crashPrompt == nil)
        try Self.saveCrash(env, at: 2_000)
        second.checkForCrash()
        #expect(second.crashPrompt == nil)

        // Turned on in Settings: the next crash offers a report, which is made and shown.
        second.crashReportsOn = true
        try Self.saveCrash(env, at: 3_000)
        let third = try Launch(env: env).model
        third.checkForCrash()
        #expect(third.crashPrompt == .offerReport)
        await third.acceptCrashPrompt()
        #expect(third.crashPrompt == nil)
        #expect(third.diagnosticReport != nil)
    }

    @Test func acceptingTheFirstAskTurnsReportsOn() async throws {
        let env = try AppEnvironment()
        try Self.saveCrash(env, at: 1_000)
        let model = try Launch(env: env).model
        model.checkForCrash()
        #expect(model.crashPrompt == .askToTurnOn)
        await model.acceptCrashPrompt()
        #expect(model.crashReportsOn == true)
        #expect(model.diagnosticReport != nil)
        #expect(env.defaults.bool(forKey: SettingsKey.sendCrashReports))
    }
}
