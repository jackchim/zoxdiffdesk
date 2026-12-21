import AppKit
import Diagnostics
import Foundation
import GitKit
import OSLog
import SwiftUI
#if canImport(MetricKit)
import MetricKit
#endif

// MARK: - Logs and "帮助 > 生成诊断包" (M2-24, design plan §10b)

/// A diagnostic report written to disk, for the user to look at before sending it anywhere.
public struct DiagnosticReportResult: Sendable, Identifiable {
    /// The report folder.
    public var folder: URL
    /// The same folder as a zip file, when it could be made.
    public var zip: URL?
    /// Every file in the folder.
    public var files: [URL]

    /// The folder.
    public var id: URL { folder }
}

extension RepositoryModel {
    /// Where the rolling log files are kept: `Application Support/ZoxDiffDesk/Logs/`.
    nonisolated static func logDirectory(_ paths: AppPaths) -> URL { paths.directory.appendingPathComponent("Logs", isDirectory: true) }

    /// Sends `notice` and above to the rolling log file, redacted with this Mac's salt.
    public static func configureLogging(paths: AppPaths, defaults: UserDefaults) {
        let key = "diagnosticsSalt"
        let salt: String
        if let s = defaults.string(forKey: key) { salt = s } else {
            salt = UUID().uuidString
            defaults.set(salt, forKey: key)
        }
        AppLog.configure(file: RollingLogFile(directory: logDirectory(paths)),
                         redactor: Redactor(home: NSHomeDirectory(), salt: salt))
    }

    /// Settings written to a report. The author name and the last repository are left out;
    /// the git path is written as a hash.
    private static let reportedSettings = [
        SettingsKey.contextLines, SettingsKey.restoreLastSession, SettingsKey.theme, SettingsKey.tabWidth,
        SettingsKey.gitPath, SettingsKey.diffAlgorithm, SettingsKey.renameThreshold,
        SettingsKey.showWhitespaceChanges, SettingsKey.autoStatus, SettingsKey.checkForUpdates,
        SettingsKey.sendCrashReports, SettingsKey.crashReportsAsked, SettingsKey.version, PreferenceKey.layout, PreferenceKey.showFileTree,
        PreferenceKey.fileTreeWidth, PreferenceKey.workingTreeListWidth,
        PreferenceKey.fontSize, PreferenceKey.fontFamily, PreferenceKey.wrapLines,
    ]

    /// Writes a diagnostic report under `Application Support/ZoxDiffDesk/Diagnostics/` and
    /// zips it. Nothing is sent anywhere.
    public func makeDiagnosticReport(now: Date = Date()) async throws -> DiagnosticReportResult {
        let dir = (paths ?? .standard).directory
        var input = DiagnosticInput()
        let info = Bundle.main.infoDictionary ?? [:]
        input.appVersion = info["CFBundleShortVersionString"] as? String ?? "development"
        input.appBuild = info["CFBundleVersion"] as? String ?? "?"
        input.model = Self.machineModel()
        let customGit = defaults.string(forKey: SettingsKey.gitPath)
        if let git = try? await GitLocator().locate(customPath: customGit) {
            input.gitPath = git.url.path; input.gitVersion = git.version.description
        }
        for key in Self.reportedSettings {
            if let v = defaults.object(forKey: key) { input.settings[key] = "\(v)" }
        }
        if defaults.object(forKey: SettingsKey.exportTemplate) != nil { input.settings[SettingsKey.exportTemplate] = "custom" }
        input.pathSettings = [SettingsKey.gitPath]
        if let summary = try? await store?.summary() {
            input.databaseVersion = summary.version
            input.databaseRows = summary.rows
            input.lastIntegrityCheck = summary.lastIntegrityCheck
        }
        input.unifiedLog = Self.unifiedLog()
        input.metricPayloads = Self.metricPayloads(paths ?? .standard)

        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss"
        let folder = dir.appendingPathComponent("Diagnostics", isDirectory: true)
            .appendingPathComponent("ZoxDiffDesk-report-\(f.string(from: now))", isDirectory: true)
        let logs = AppLog.file
        let redactor = Redactor(home: NSHomeDirectory(), salt: defaults.string(forKey: "diagnosticsSalt") ?? "")
        let finished = input
        let files = try await Task.detached {
            try DiagnosticReport.write(finished, logs: logs, redactor: redactor, to: folder, now: now)
        }.value
        let zip = await Task.detached { Self.zip(folder) }.value
        AppLog.notice(.ui, "diagnostic report written, \(files.count) files")
        return DiagnosticReportResult(folder: folder, zip: zip, files: files)
    }

    /// "帮助 > 生成诊断包": writes the report and shows its files.
    public func showDiagnosticReport() async {
        do {
            diagnosticReport = try await makeDiagnosticReport()
        } catch {
            errorTitle = L("Can't make the diagnostic report"); errorMessage = error.localizedDescription
        }
    }

    /// `hw.model`, such as "Mac14,2".
    nonisolated static func machineModel() -> String {
        var size = 0
        guard sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 0 else { return "?" }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname("hw.model", &bytes, &size, nil, 0) == 0 else { return "?" }
        return String(decoding: bytes.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// This run's entries from the unified log, for the app's subsystem only; the newest 5000.
    nonisolated static func unifiedLog() -> String? {
        guard let store = try? OSLogStore(scope: .currentProcessIdentifier),
              let entries = try? store.getEntries(matching: NSPredicate(format: "subsystem == %@", AppLog.subsystem))
        else { return nil }
        var lines: [String] = []
        for case let e as OSLogEntryLog in entries {
            lines.append("\(e.date.ISO8601Format()) \(e.level.rawValue) \(e.category) \(e.composedMessage)")
            if lines.count > 10_000 { lines.removeFirst(5_000) }
        }
        return lines.suffix(5_000).joined(separator: "\n") + "\n"
    }

    /// MetricKit diagnostics saved by `MetricKitCollector`.
    nonisolated static func metricPayloads(_ paths: AppPaths) -> [Data] {
        let dir = logDirectory(paths).appendingPathComponent("MetricKit", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.sorted { $0.path < $1.path }.suffix(20)
            .compactMap { try? Data(contentsOf: $0) }
    }

    /// Zips `folder` beside itself with `ditto`; nil if that fails.
    nonisolated static func zip(_ folder: URL) -> URL? {
        let out = folder.appendingPathExtension("zip")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-c", "-k", "--keepParent", folder.path, out.path]
        do { try p.run() } catch { return nil }
        p.waitUntilExit()
        return p.terminationStatus == 0 ? out : nil
    }
}

#if canImport(MetricKit)
/// Keeps the hang and crash diagnostics MetricKit delivers (§10b), for the next report.
public final class MetricKitCollector: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    private let directory: URL

    /// Starts receiving diagnostics into `Logs/MetricKit/`.
    public init(paths: AppPaths) {
        directory = RepositoryModel.logDirectory(paths).appendingPathComponent("MetricKit", isDirectory: true)
        super.init()
        MXMetricManager.shared.add(self)
    }

    deinit { MXMetricManager.shared.remove(self) }

    /// Saves each payload as JSON, keeping the newest 20.
    public func didReceive(_ payloads: [MXDiagnosticPayload]) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var crashed = false
        for p in payloads {
            // Crash diagnostics get their own prefix so the next launch can ask about them (M3-12).
            let isCrash = !(p.crashDiagnostics ?? []).isEmpty
            crashed = crashed || isCrash
            let prefix = isCrash ? CrashReporting.crashFilePrefix : "diagnostic-"
            let name = "\(prefix)\(Int(p.timeStampEnd.timeIntervalSince1970))-\(UUID().uuidString.prefix(8)).json"
            try? p.jsonRepresentation().write(to: directory.appendingPathComponent(name), options: .atomic)
        }
        let files = ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [])
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        for old in files.dropLast(20) { try? FileManager.default.removeItem(at: old) }
        AppLog.notice(.ui, "MetricKit delivered \(payloads.count) diagnostics")
        if crashed {
            DispatchQueue.main.async { NotificationCenter.default.post(name: .zddCrashDiagnosed, object: nil) }
        }
    }
}
#endif

/// Lists the report's files so the user can look before deciding to send it (§10b).
struct DiagnosticReportSheet: View {
    let report: DiagnosticReportResult
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Diagnostic Report")).font(.headline)
            Text(L("The report has app, system and git versions, settings, logs and database row counts. It has no source code, commit messages or comments, and your home folder and email addresses are removed. Nothing is sent: you decide whether to send it."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            List(report.files, id: \.self) { url in
                Text(url.path.replacingOccurrences(of: report.folder.path + "/", with: ""))
                    .font(.system(.body, design: .monospaced))
            }
            .frame(minHeight: 180)
            HStack {
                Button(L("Show in Finder")) {
                    NSWorkspace.shared.activateFileViewerSelecting([report.zip ?? report.folder])
                }
                Spacer()
                Button(L("Done")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(width: 520, height: 420)
    }
}
