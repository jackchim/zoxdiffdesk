import Foundation

public struct GitVersion: Comparable, Hashable, Sendable, CustomStringConvertible {
    public var major: Int, minor: Int, patch: Int
    public init(_ major: Int, _ minor: Int, _ patch: Int = 0) { self.major = major; self.minor = minor; self.patch = patch }

    /// Parses `git version 2.39.3 (Apple Git-146)`, `git version 2.47.1`, `git version 2.45.2.windows.1`.
    public init?(versionOutput: String) {
        guard let r = versionOutput.range(of: "git version ") else { return nil }
        let rest = versionOutput[r.upperBound...].prefix { !$0.isWhitespace }
        let parts = rest.split(separator: ".").prefix(3).map { Int($0.prefix { $0.isNumber }) }
        guard parts.count >= 2, let a = parts[0], let b = parts[1] else { return nil }
        self.init(a, b, parts.count > 2 ? (parts[2] ?? 0) : 0)
    }

    public static func < (l: GitVersion, r: GitVersion) -> Bool {
        (l.major, l.minor, l.patch) < (r.major, r.minor, r.patch)
    }
    public var description: String { "\(major).\(minor).\(patch)" }

    /// Minimum supported version (design plan §9.3).
    public static let minimum = GitVersion(2, 30, 0)
    /// `GIT_NO_LAZY_FETCH` is honoured from this version on; older ones rely on `protocol.allow=never`.
    public static let noLazyFetch = GitVersion(2, 44, 0)
}

public struct GitExecutable: Sendable, Hashable {
    public var url: URL
    public var version: GitVersion
    public init(url: URL, version: GitVersion) { self.url = url; self.version = version }
}

/// Finds a usable git (design plan §9.3):
/// custom path → /opt/homebrew/bin/git → /usr/local/bin/git → `xcrun --find git`
/// (only when `xcode-select -p` succeeds) → /usr/bin/git (likewise).
///
/// On macOS `/usr/bin/git` is a shim that opens a system install dialog when the command line
/// tools are missing, so it is never run before `xcode-select -p` has succeeded.
public struct GitLocator: Sendable {
    public typealias Runner = @Sendable (_ executable: String, _ args: [String]) async -> (status: Int32, stdout: String)?
    public typealias Exists = @Sendable (_ path: String) -> Bool

    var run: Runner
    var isExecutable: Exists
    var isMacOS: Bool

    public init(run: @escaping Runner = GitLocator.defaultRunner,
                isExecutable: @escaping Exists = { FileManager.default.isExecutableFile(atPath: $0) },
                isMacOS: Bool = GitLocator.hostIsMacOS) {
        self.run = run; self.isExecutable = isExecutable; self.isMacOS = isMacOS
    }

    public static var hostIsMacOS: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    /// Candidate paths in search order. Candidates that need the command line tools are only
    /// included after `xcode-select -p` succeeded.
    public func candidates(customPath: String?) async -> [String] {
        var c: [String] = []
        if let p = customPath, !p.isEmpty { c.append(p) }
        c += ["/opt/homebrew/bin/git", "/usr/local/bin/git"]
        if isMacOS {
            if let sel = await run("/usr/bin/xcode-select", ["-p"]), sel.status == 0 {
                if let x = await run("/usr/bin/xcrun", ["--find", "git"]), x.status == 0 {
                    let p = x.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !p.isEmpty { c.append(p) }
                }
                c.append("/usr/bin/git")
            }
        } else {
            c.append("/usr/bin/git")
        }
        var seen = Set<String>()
        return c.filter { seen.insert($0).inserted }
    }

    /// Returns the first candidate that runs and is new enough.
    /// - Throws: `GitError.notFound`, or `.versionTooOld` when only old versions were found.
    public func locate(customPath: String? = nil, minimum: GitVersion = .minimum) async throws -> GitExecutable {
        var tooOld: GitVersion?
        for path in await candidates(customPath: customPath) where isExecutable(path) {
            guard let out = await run(path, ["--version"]), out.status == 0,
                  let v = GitVersion(versionOutput: out.stdout) else { continue }
            if v >= minimum { return GitExecutable(url: URL(fileURLWithPath: path), version: v) }
            tooOld = max(tooOld ?? v, v)
        }
        if let v = tooOld { throw GitError.versionTooOld(found: v, required: minimum) }
        throw GitError.notFound
    }

    public static let defaultRunner: Runner = { exe, args in
        await withCheckedContinuation { (cont: CheckedContinuation<(status: Int32, stdout: String)?, Never>) in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: exe)
            p.arguments = args
            p.environment = ProcessRunner.sanitizedEnvironment()
            p.standardInput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            let out = Pipe()
            p.standardOutput = out
            do { try p.run() } catch { cont.resume(returning: nil); return }
            let data = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            cont.resume(returning: (p.terminationStatus, String(decoding: data, as: UTF8.self)))
        }
    }
}
