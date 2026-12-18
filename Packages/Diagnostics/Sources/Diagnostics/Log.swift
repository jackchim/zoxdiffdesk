import Foundation
#if canImport(os)
import os
#endif

// MARK: - Local logs (M2-24, design plan §10b "本地日志与诊断")

/// The log categories of §10b's table. Each is an `os.Logger` category.
public enum LogCategory: String, CaseIterable, Sendable {
    /// Subcommand, time, exit status and error code of git calls (never paths or arguments).
    case git
    /// Files and lines parsed, and why a file was shown in reduced form.
    case diff
    /// Language, parse time, cache hits.
    case highlight
    /// Migrations, backups, integrity checks, SQLite error codes.
    case store
    /// File-watcher batches.
    case watch
    /// Interface errors and stalls.
    case ui
    /// Update checks.
    case update
}

/// How important an entry is. `notice` and above also go to the rolling log file.
public enum LogLevel: String, Comparable, Sendable {
    /// Development builds only.
    case debug
    /// Normal flow, system log only.
    case info
    /// Normal flow worth keeping.
    case notice
    /// One of the error table's codes.
    case error
    /// A bug in the app.
    case fault

    private var rank: Int {
        switch self {
        case .debug: 0
        case .info: 1
        case .notice: 2
        case .error: 3
        case .fault: 4
        }
    }

    public static func < (a: LogLevel, b: LogLevel) -> Bool { a.rank < b.rank }
}

/// The app's log: the system's unified log, plus a rolling file of `notice` and above (§10b).
///
/// Rules (§10b): never log content (source, commit messages, comment text, author emails);
/// log repository paths only as `AppLog.path(_:)` hashes; give every error its stable code.
/// Callers build messages from those pieces only. As a second line of defence every message
/// is passed through the `Redactor` before it is stored.
public enum AppLog {
    /// The unified log's subsystem.
    public static let subsystem = Bundle.main.bundleIdentifier ?? "ZoxDiffDesk"

    private static let state = LogState()

    /// Starts writing `notice` and above to `file`. Until called, entries go to the system log only.
    public static func configure(file: RollingLogFile?, redactor: Redactor) {
        state.set(file: file, redactor: redactor)
    }

    /// The rolling file, if configured.
    public static var file: RollingLogFile? { state.file }

    /// A stable, irreversible token for a path, the same for the same path on this Mac.
    public static func path(_ path: String) -> String { state.redactor.hashPath(path) }

    /// Logs one entry. `code` is an error-table code such as `git.notFound`.
    public static func log(_ level: LogLevel, _ category: LogCategory, _ message: String, code: String? = nil) {
        let r = state.redactor
        var text = r.redact(message)
        if let code { text = "code=\(code) " + text }
        #if canImport(os)
        let logger = state.logger(category)
        switch level {
        case .debug: logger.debug("\(text, privacy: .public)")
        case .info: logger.info("\(text, privacy: .public)")
        case .notice: logger.notice("\(text, privacy: .public)")
        case .error: logger.error("\(text, privacy: .public)")
        case .fault: logger.fault("\(text, privacy: .public)")
        }
        #endif
        guard level >= .notice, let file = state.file else { return }
        file.append(RollingLogFile.line(level: level, category: category, text: text, date: Date()))
    }

    /// `log(.info, …)`.
    public static func info(_ category: LogCategory, _ message: String) { log(.info, category, message) }
    /// `log(.notice, …)`.
    public static func notice(_ category: LogCategory, _ message: String) { log(.notice, category, message) }
    /// `log(.error, …)` with the error's code.
    public static func error(_ category: LogCategory, code: String, _ message: String = "") {
        log(.error, category, message, code: code)
    }
}

/// The configuration behind `AppLog`, safe from any thread.
private final class LogState: @unchecked Sendable {
    private let lock = NSLock()
    private var _file: RollingLogFile?
    private var _redactor = Redactor(home: NSHomeDirectory(), salt: "")
    #if canImport(os)
    private var loggers: [LogCategory: Logger] = [:]
    #endif

    func set(file: RollingLogFile?, redactor: Redactor) { lock.withLock { _file = file; _redactor = redactor } }
    var file: RollingLogFile? { lock.withLock { _file } }
    var redactor: Redactor { lock.withLock { _redactor } }

    #if canImport(os)
    func logger(_ c: LogCategory) -> Logger {
        lock.withLock {
            if let l = loggers[c] { return l }
            let l = Logger(subsystem: AppLog.subsystem, category: c.rawValue)
            loggers[c] = l
            return l
        }
    }
    #endif
}

/// `Logs/zdd.log`, moved to `zdd.1.log` and `zdd.2.log` as it fills (§10b: 5 MB each, three kept).
public final class RollingLogFile: @unchecked Sendable {
    /// The folder holding the files.
    public let directory: URL
    /// A file is rolled over before it would grow past this.
    public let maxBytes: Int
    /// How many files are kept, the current one included.
    public let keep: Int

    private let lock = NSLock()

    /// Uses `directory`, creating it when needed.
    public init(directory: URL, maxBytes: Int = 5 * 1024 * 1024, keep: Int = 3) {
        self.directory = directory; self.maxBytes = max(maxBytes, 1024); self.keep = max(keep, 1)
    }

    /// The file being written.
    public var current: URL { name(0) }

    /// Every file, oldest first.
    public var files: [URL] {
        (0..<keep).reversed().map(name).filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// One line: `<ISO-8601 time> <level> <category> <text>`.
    public static func line(level: LogLevel, category: LogCategory, text: String, date: Date) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: " ")
        return "\(Self.timestamp(date)) \(level.rawValue) \(category.rawValue) \(flat)\n"
    }

    /// Appends a line, rolling over first if the file is full. Failures are ignored: logging
    /// must never stop the app.
    public func append(_ line: String) {
        let data = Data(line.utf8)
        lock.withLock {
            let fm = FileManager.default
            try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
            let size = ((try? fm.attributesOfItem(atPath: current.path))?[.size] as? NSNumber)?.intValue ?? 0
            if size > 0, size + data.count > maxBytes { roll() }
            if let h = try? FileHandle(forWritingTo: current) {
                _ = try? h.seekToEnd()
                try? h.write(contentsOf: data)
                try? h.close()
            } else {
                try? data.write(to: current)
            }
        }
    }

    /// Every line of every file, oldest first.
    public func lines() -> [String] {
        lock.withLock {
            files.flatMap { url -> [String] in
                guard let d = try? Data(contentsOf: url) else { return [] }
                return String(decoding: d, as: UTF8.self).split(separator: "\n").map(String.init)
            }
        }
    }

    private func roll() {   // caller holds the lock
        let fm = FileManager.default
        try? fm.removeItem(at: name(keep - 1))
        for i in stride(from: keep - 2, through: 0, by: -1) where fm.fileExists(atPath: name(i).path) {
            try? fm.moveItem(at: name(i), to: name(i + 1))
        }
    }

    private func name(_ i: Int) -> URL {
        directory.appendingPathComponent(i == 0 ? "zdd.log" : "zdd.\(i).log")
    }

    static func timestamp(_ d: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: d)
    }
}

/// Counts error codes in log lines (§10b: "各错误码最近 7 天的出现次数").
public enum ErrorCounts {
    /// Codes of `error` and `fault` lines written at or after `since`.
    public static func count(_ lines: [String], since: Date) -> [String: Int] {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        var out: [String: Int] = [:]
        for line in lines {
            let parts = line.split(separator: " ", maxSplits: 4)
            guard parts.count >= 4, parts[1] == "error" || parts[1] == "fault",
                  let date = f.date(from: String(parts[0])), date >= since else { continue }
            guard let token = parts.dropFirst(3).joined(separator: " ").split(separator: " ")
                .first(where: { $0.hasPrefix("code=") }) else { continue }
            out[String(token.dropFirst(5)), default: 0] += 1
        }
        return out
    }
}
