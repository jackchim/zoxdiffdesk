import Foundation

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

    public func move(_ from: String, to: String) throws { try run(["mv", from, to]) }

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

    /// Runs any program and returns (status, stdout, stderr).
    public static func exec(_ exe: String, _ args: [String], cwd: URL, env: [String: String] = [:]) throws -> (Int32, Data, Data) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        p.currentDirectoryURL = cwd
        var e = ProcessInfo.processInfo.environment
        e["LC_ALL"] = "C"
        e["GIT_CONFIG_NOSYSTEM"] = "1"
        e["GIT_CONFIG_GLOBAL"] = "/dev/null"
        for (k, v) in env { e[k] = v }
        p.environment = e
        let out = Pipe(), err = Pipe()
        p.standardOutput = out; p.standardError = err
        p.standardInput = FileHandle.nullDevice
        try p.run()
        // Read both pipes concurrently so neither can fill up and block the child.
        nonisolated(unsafe) var errData = Data()
        let g = DispatchGroup()
        g.enter()
        DispatchQueue.global().async { errData = err.fileHandleForReading.readDataToEndOfFile(); g.leave() }
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        g.wait()
        p.waitUntilExit()
        return (p.terminationStatus, outData, errData)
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
    @discardableResult
    public func script(_ name: String, _ body: String) throws -> URL {
        let f = url.deletingLastPathComponent().appendingPathComponent(name)
        try Data("#!/bin/sh\n\(body)\n".utf8).write(to: f)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: f.path)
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
