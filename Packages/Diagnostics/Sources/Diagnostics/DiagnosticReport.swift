import Foundation

/// What goes in a diagnostic report (design plan §10b "诊断包"). Nothing here may hold
/// source code, commit messages, comment text or email addresses; the writer redacts every
/// file once more anyway.
public struct DiagnosticInput: Sendable {
    /// App version and build number.
    public var appVersion = "?"
    /// See above (`appBuild`).
    public var appBuild = "?"
    /// macOS version, Mac model and memory.
    public var osVersion = ProcessInfo.processInfo.operatingSystemVersionString
    /// See above (`model`).
    public var model = "?"
    /// See above (`memoryBytes`).
    public var memoryBytes = ProcessInfo.processInfo.physicalMemory
    /// The git program in use, its version and the backend kind.
    public var gitPath: String?
    /// See above (`gitVersion`).
    public var gitVersion: String?
    /// See above (`backend`).
    public var backend = "CLIGitBackend"
    /// Settings by key. Values of keys in `pathSettings` are written as hashes.
    public var settings: [String: String] = [:]
    /// See above (`pathSettings`).
    public var pathSettings: Set<String> = []
    /// Schema version, row counts by table and the last integrity check; never any row.
    public var databaseVersion: String?
    /// See above (`databaseRows`).
    public var databaseRows: [String: Int] = [:]
    /// See above (`lastIntegrityCheck`).
    public var lastIntegrityCheck: String?
    /// The unified log of this run of the app, already limited to its subsystem.
    public var unifiedLog: String?
    /// MetricKit hang and crash diagnostics received on this Mac, as JSON.
    public var metricPayloads: [Data] = []

    /// An empty report input.
    public init() {}
}

/// Writes a diagnostic report folder (§10b) for the user to look at before they decide to send it.
public enum DiagnosticReport {
    /// Writes the report into `folder` (created, and expected to be empty) and returns the
    /// files written, sorted by name. Logs are copied from `logs`; error counts cover 7 days.
    @discardableResult
    public static func write(_ input: DiagnosticInput, logs: RollingLogFile?, redactor: Redactor,
                             to folder: URL, now: Date = Date()) throws -> [URL] {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var written: [URL] = []
        func put(_ name: String, _ text: String) throws {
            let url = folder.appendingPathComponent(name)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(redactor.redact(text).utf8).write(to: url, options: .atomic)
            written.append(url)
        }

        try put("system.txt", """
            App: \(input.appVersion) (\(input.appBuild))
            macOS: \(input.osVersion)
            Model: \(input.model)
            Memory: \(input.memoryBytes / 1_048_576) MB
            Report made: \(RollingLogFile.timestamp(now))

            """)
        try put("git.txt", """
            git: \(input.gitPath ?? "not found")
            Version: \(input.gitVersion ?? "?")
            Backend: \(input.backend)

            """)
        let settings = input.settings.keys.sorted().map { key -> String in
            let value = input.settings[key] ?? ""
            let shown = input.pathSettings.contains(key) && !value.isEmpty ? redactor.hashPath(value) : value
            return "\(key) = \(shown)"
        }
        try put("settings.txt", settings.joined(separator: "\n") + "\n")
        let rows = input.databaseRows.keys.sorted().map { "\($0): \(input.databaseRows[$0] ?? 0) rows" }
        try put("database.txt", """
            Schema: \(input.databaseVersion ?? "?")
            Last integrity check: \(input.lastIntegrityCheck ?? "not run")
            \(rows.joined(separator: "\n"))

            """)
        let lines = logs?.lines() ?? []
        let counts = ErrorCounts.count(lines, since: now.addingTimeInterval(-7 * 86_400))
        let countText = counts.isEmpty ? "No errors in the last 7 days.\n"
            : counts.keys.sorted().map { "\($0): \(counts[$0] ?? 0)" }.joined(separator: "\n") + "\n"
        try put("error-counts.txt", countText)
        for url in logs?.files ?? [] {
            let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            try put("logs/" + url.lastPathComponent, text)
        }
        if let u = input.unifiedLog { try put("unified-log.txt", u) }
        for (i, p) in input.metricPayloads.enumerated() {
            try put("metrickit/diagnostic-\(i + 1).json", String(decoding: p, as: UTF8.self))
        }
        return written.sorted { $0.path < $1.path }
    }
}
