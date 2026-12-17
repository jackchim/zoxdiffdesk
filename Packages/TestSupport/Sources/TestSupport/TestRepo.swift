import Foundation
import GitKit

/// A throwaway git repository in a temporary directory, built with the system git.
/// Commits use fixed identities and dates so object names are reproducible.
public final class TestRepo: @unchecked Sendable {
    public let url: URL
    public let git: String
    private var tick = 0

    public static func gitPath() -> String {
        for p in ["/opt/homebrew/bin/git", "/usr/local/bin/git", "/usr/bin/git"]
        where FileManager.default.isExecutableFile(atPath: p) { return p }
        return "/usr/bin/git"
    }

    public init(name: String = "repo", objectFormat: String? = nil) throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("zdd-tests-\(UUID().uuidString)", isDirectory: true)
        url = base.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        git = Self.gitPath()
        var args = ["init", "-q", "-b", "main"]
        if let f = objectFormat { args.append("--object-format=\(f)") }
        try run(args)
        try run(["config", "user.name", "ZDD Test"])
        try run(["config", "user.email", "test@example.invalid"])
        try run(["config", "commit.gpgsign", "false"])
        try run(["config", "core.autocrlf", "false"])
    }

    deinit { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

    public func file(_ path: String) -> URL { url.appendingPathComponent(path) }

    @discardableResult
    public func write(_ path: String, _ content: String) throws -> URL {
        try write(path, data: Data(content.utf8))
    }

    @discardableResult
    public func write(_ path: String, data: Data) throws -> URL {
        let f = file(path)
        try FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: f)
        return f
    }

    public func write(_ path: String, lines: ClosedRange<Int>) throws {
        try write(path, lines.map { "line \($0)\n" }.joined())
    }

    public func remove(_ path: String) throws { try FileManager.default.removeItem(at: file(path)) }

    public func move(_ from: String, to: String) throws {
        try FileManager.default.createDirectory(at: file(to).deletingLastPathComponent(), withIntermediateDirectories: true)
        try run(["mv", from, to])
    }

    /// Stages everything and commits; returns the new commit's object name.
    @discardableResult
    public func commit(_ message: String) throws -> String {
        try run(["add", "-A"])
        tick += 1
        let date = "\(1_700_000_000 + tick * 60) +0000"
        try run(["commit", "-q", "--allow-empty", "-m", message],
                env: ["GIT_AUTHOR_DATE": date, "GIT_COMMITTER_DATE": date])
        return try head()
    }

    public func head() throws -> String {
        try output(["rev-parse", "HEAD"]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @discardableResult
    public func run(_ args: [String], env: [String: String] = [:]) throws -> Data {
        let (status, out, err) = try Self.exec(git, args, cwd: url, env: env)
        guard status == 0 else {
            throw NSError(domain: "TestRepo", code: Int(status), userInfo: [
                NSLocalizedDescriptionKey: "git \(args.joined(separator: " ")) failed: \(String(decoding: err, as: UTF8.self))"])
        }
        return out
    }

    public func output(_ args: [String]) throws -> String { String(decoding: try run(args), as: UTF8.self) }

    /// Runs git in `cwd` and returns (status, stdout, stderr). Uses `GitKit.BlockingProcess`
    /// rather than Foundation's `Process`, whose `waitUntilExit` can stall under Swift Testing.
    public static func exec(_ git: String, _ args: [String], cwd: URL, env: [String: String] = [:]) throws -> (Int32, Data, Data) {
        var e = ProcessInfo.processInfo.environment
        e["LC_ALL"] = "C"
        e["GIT_CONFIG_NOSYSTEM"] = "1"
        e["GIT_CONFIG_GLOBAL"] = "/dev/null"
        for (k, v) in env { e[k] = v }
        let r = try BlockingProcess.run(git, ["-C", cwd.path] + args, environment: e)
        return (r.status, r.stdout, r.stderr)
    }

    /// Clones this repository next to it (removed with it). `extra` can add `--depth 1` etc.;
    /// a shallow clone needs a `file://` source, so that is what is passed.
    @discardableResult
    public func clone(as name: String, extra: [String] = []) throws -> URL {
        let dst = url.deletingLastPathComponent().appendingPathComponent(name, isDirectory: true)
        let (status, _, err) = try Self.exec(git, ["clone", "-q"] + extra + [url.absoluteString, dst.path],
                                             cwd: url.deletingLastPathComponent())
        guard status == 0 else {
            throw NSError(domain: "TestRepo", code: Int(status), userInfo: [
                NSLocalizedDescriptionKey: "git clone failed: \(String(decoding: err, as: UTF8.self))"])
        }
        return dst
    }

    /// Directory for sentinel files that must never be created.
    public lazy var sentinelDir: URL = {
        let d = url.deletingLastPathComponent().appendingPathComponent("sentinels", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    public var sentinels: [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: sentinelDir.path))?.sorted() ?? []
    }

    /// Writes an executable shell script outside the repository.
    ///
    /// The file is written by a short-lived `/bin/sh`, not by this process. On Linux a write
    /// descriptor opened here can be inherited by a process that a parallel test forks at the
    /// same moment, and while any process holds it, exec fails with "Text file busy" (seen in
    /// CI). That would also let a hardening test pass for the wrong reason.
    @discardableResult
    public func script(_ name: String, _ body: String) throws -> URL {
        let f = url.deletingLastPathComponent().appendingPathComponent(name)
        let r = try BlockingProcess.run("/bin/sh", ["-c", "printf '%s' \"$1\" > \"$2\" && chmod 755 \"$2\"", "sh",
                                                    "#!/bin/sh\n\(body)\n", f.path],
                                        environment: ProcessInfo.processInfo.environment)
        guard r.status == 0 else {
            throw NSError(domain: "TestRepo", code: Int(r.status), userInfo: [
                NSLocalizedDescriptionKey: "writing \(name) failed: \(String(decoding: r.stderr, as: UTF8.self))"])
        }
        return f
    }

    /// Locates the repository root (the directory with Package.swift) from a source file path.
    public static func packageRoot(from file: String = #filePath) -> URL {
        var u = URL(fileURLWithPath: file).deletingLastPathComponent()
        while u.path != "/" {
            if FileManager.default.fileExists(atPath: u.appendingPathComponent("Package.swift").path)
                && FileManager.default.fileExists(atPath: u.appendingPathComponent("Packages").path) { return u }
            u.deleteLastPathComponent()
        }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    }
}
