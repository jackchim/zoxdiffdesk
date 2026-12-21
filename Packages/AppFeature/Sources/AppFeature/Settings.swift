import Foundation
import GitKit
import ReviewStore

/// Keys of the settings window (design plan §7 "设置项", M2-16), stored in `UserDefaults`.
public enum SettingsKey {
    /// Version of the stored settings (§10b); bumped when a key is renamed or changes meaning.
    public static let version = "settingsVersion"
    /// Unchanged lines shown around each change (0–20).
    public static let contextLines = "diffContextLines"
    /// Reopens the last repository at launch.
    public static let restoreLastSession = "restoreLastSession"
    /// "system", "light" or "dark".
    public static let theme = "appearanceTheme"
    /// Spaces per tab in the diff (1–16).
    public static let tabWidth = "diffTabWidth"
    /// The git program to use; empty finds one (§4.2).
    public static let gitPath = "gitExecutablePath"
    /// A `DiffOptions.Algorithm` raw value.
    public static let diffAlgorithm = "diffAlgorithm"
    /// Rename similarity in percent (`-M`).
    public static let renameThreshold = "diffRenameThreshold"
    /// "显示空白差异": on shows whitespace-only changes; off passes `-w` to git (US-16).
    public static let showWhitespaceChanges = "showWhitespaceChanges"
    /// Moves a commit's review status by itself (design plan §5 state chart); off by default.
    public static let autoStatus = "autoReviewStatus"
    /// The Markdown export template, as JSON of `MarkdownTemplate`; absent uses the built-in one.
    public static let exportTemplate = "markdownExportTemplate"
    /// Reserved; this build never checks for updates.
    public static let checkForUpdates = "checkForUpdates"
    /// "崩溃报告" (M3-12): after a crash, offer to make a diagnostic report. Off by default.
    /// Nothing is sent: the user looks at the report and sends it themselves, or not.
    public static let sendCrashReports = "sendCrashReports"
    /// Whether the user was asked, after a first crash, to turn crash reports on.
    public static let crashReportsAsked = "crashReportsAsked"
    /// The end time (seconds since 1970) of the newest crash already handled.
    public static let crashReportsLastSeen = "crashReportsLastSeen"
}

/// Reads the settings with their defaults.
public struct AppSettings: Sendable {
    /// The version this build writes.
    public static let currentVersion = 1

    /// See `SettingsKey.contextLines`.
    public var contextLines = 3
    /// See `SettingsKey.restoreLastSession`.
    public var restoreLastSession = true
    /// See `SettingsKey.theme`.
    public var theme = "system"
    /// See `SettingsKey.tabWidth`.
    public var tabWidth = 4
    /// See `SettingsKey.gitPath`.
    public var gitPath = ""
    /// See `SettingsKey.diffAlgorithm`.
    public var diffAlgorithm: DiffOptions.Algorithm = .histogram
    /// See `SettingsKey.renameThreshold`.
    public var renameThreshold = 50
    /// See `SettingsKey.showWhitespaceChanges`.
    public var showWhitespaceChanges = true
    /// See `SettingsKey.autoStatus`.
    public var autoStatus = false

    /// The defaults.
    public init() {}

    /// Reads `d`, clamping values to their allowed ranges.
    public init(_ d: UserDefaults) {
        if let v = d.object(forKey: SettingsKey.contextLines) as? Int { contextLines = min(max(v, 0), 20) }
        if let v = d.object(forKey: SettingsKey.restoreLastSession) as? Bool { restoreLastSession = v }
        if let v = d.string(forKey: SettingsKey.theme), ["system", "light", "dark"].contains(v) { theme = v }
        if let v = d.object(forKey: SettingsKey.tabWidth) as? Int { tabWidth = min(max(v, 1), 16) }
        gitPath = d.string(forKey: SettingsKey.gitPath) ?? ""
        if let v = d.string(forKey: SettingsKey.diffAlgorithm).flatMap(DiffOptions.Algorithm.init(rawValue:)) { diffAlgorithm = v }
        if let v = d.object(forKey: SettingsKey.renameThreshold) as? Int { renameThreshold = min(max(v, 1), 100) }
        if let v = d.object(forKey: SettingsKey.showWhitespaceChanges) as? Bool { showWhitespaceChanges = v }
        if let v = d.object(forKey: SettingsKey.autoStatus) as? Bool { autoStatus = v }
    }

    /// The git options these settings ask for. Large bodies are always deferred (§6.2).
    public var diffOptions: DiffOptions {
        var o = DiffOptions()
        o.context = contextLines
        o.ignoreWhitespace = !showWhitespaceChanges
        o.algorithm = diffAlgorithm
        o.renameThreshold = renameThreshold
        o.deferLargeBodies = true
        return o
    }

    /// Brings stored settings up to `currentVersion` (§10b: step by step, unknown keys ignored).
    /// Version 1 is the first; there is nothing to convert yet.
    public static func migrate(_ d: UserDefaults) {
        let stored = d.integer(forKey: SettingsKey.version)
        guard stored < currentVersion else { return }
        d.set(currentVersion, forKey: SettingsKey.version)
    }

    /// The stored export template, if the user changed it.
    public static func exportTemplate(_ d: UserDefaults) -> MarkdownTemplate? {
        guard let data = d.data(forKey: SettingsKey.exportTemplate) else { return nil }
        return try? JSONDecoder().decode(MarkdownTemplate.self, from: data)
    }

    /// Stores `t`, or removes the stored template when `t` is nil.
    public static func setExportTemplate(_ t: MarkdownTemplate?, _ d: UserDefaults) {
        if let t, let data = try? JSONEncoder().encode(t) { d.set(data, forKey: SettingsKey.exportTemplate) }
        else { d.removeObject(forKey: SettingsKey.exportTemplate) }
    }
}
