import Diagnostics
import Foundation

// MARK: - Crash report switch (M3-12, design plan §9 "隐私" and §10b "诊断包")

/// What to ask after the app crashed.
public enum CrashPrompt: Equatable, Sendable {
    /// Crash reports are on: offer to make a diagnostic report now.
    case offerReport
    /// The first crash with crash reports off: ask once whether to turn them on.
    case askToTurnOn
}

extension Notification.Name {
    /// Posted on the main thread when MetricKit delivers a crash diagnostic.
    static let zddCrashDiagnosed = Notification.Name("zddCrashDiagnosed")
}

/// Finds crashes the user has not been asked about, from the crash diagnostics MetricKit saves.
///
/// Nothing is ever sent. Crash reports are off by default; the first crash after that asks once
/// whether to turn them on (§9). With them on, each crash leads to an offer to make a diagnostic
/// report, which the user looks at and sends themselves, or not (§10b).
enum CrashReporting {
    /// The file name prefix MetricKit crash diagnostics are saved under.
    static let crashFilePrefix = "crash-"

    /// The crash diagnostics saved in `Logs/MetricKit/`, by the time each one ended (seconds
    /// since 1970, from the file name).
    static func crashTimes(_ paths: AppPaths) -> [Int] {
        let dir = RepositoryModel.logDirectory(paths).appendingPathComponent("MetricKit", isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.compactMap { name in
            guard name.hasPrefix(crashFilePrefix), name.hasSuffix(".json") else { return nil }
            return Int(name.dropFirst(crashFilePrefix.count).prefix { $0.isNumber })
        }.sorted()
    }

    /// What to ask, given whether crash reports are on and whether the user was asked before.
    static func prompt(reportsOn: Bool, askedBefore: Bool) -> CrashPrompt? {
        if reportsOn { return .offerReport }
        return askedBefore ? nil : .askToTurnOn
    }
}

extension RepositoryModel {
    /// Whether the app offers a diagnostic report after a crash ("崩溃报告", off by default).
    public var crashReportsOn: Bool {
        get { defaults.bool(forKey: SettingsKey.sendCrashReports) }
        set { defaults.set(newValue, forKey: SettingsKey.sendCrashReports) }
    }

    /// Looks for crashes newer than the last one handled and sets `crashPrompt`. Called at
    /// launch and when MetricKit delivers a crash. With no log folder (tests without paths)
    /// there is nothing to find.
    public func checkForCrash() {
        guard let paths, let newest = CrashReporting.crashTimes(paths).last else { return }
        let seen = defaults.integer(forKey: SettingsKey.crashReportsLastSeen)
        guard newest > seen else { return }
        defaults.set(newest, forKey: SettingsKey.crashReportsLastSeen)
        let asked = defaults.bool(forKey: SettingsKey.crashReportsAsked)
        guard let p = CrashReporting.prompt(reportsOn: crashReportsOn, askedBefore: asked) else { return }
        if p == .askToTurnOn { defaults.set(true, forKey: SettingsKey.crashReportsAsked) }
        AppLog.notice(.ui, "crash found, prompt \(p == .offerReport ? "offer report" : "ask to turn on")")
        crashPrompt = p
    }

    /// "Make Report" (or "Turn On and Make Report"): turns crash reports on if asked to, then
    /// makes the diagnostic report and shows its files. Nothing is sent.
    public func acceptCrashPrompt() async {
        guard let p = crashPrompt else { return }
        crashPrompt = nil
        if p == .askToTurnOn { crashReportsOn = true }
        await showDiagnosticReport()
    }

    /// "Not Now".
    public func dismissCrashPrompt() {
        crashPrompt = nil
    }
}
