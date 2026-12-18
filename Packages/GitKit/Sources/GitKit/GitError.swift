import Foundation

/// Errors from the git layer. Each case has a stable code (design plan §4.8, table "出错与降级处理")
/// that is logged and that the UI maps to a message and a recovery action.
public enum GitError: Error, Equatable, Sendable, CustomStringConvertible {
    case notFound
    case versionTooOld(found: GitVersion, required: GitVersion)
    case launchFailed(String)
    case failed(status: Int32, stderr: String, arguments: [String])
    case dubiousOwnership(path: String?)
    case notARepository
    case indexLocked
    case missingObject(String)
    case corrupt(String)
    case timedOut(seconds: Int)
    case invalidObjectID(String)
    case badOutput(String)

    public var code: String {
        switch self {
        case .notFound: "git.notFound"
        case .versionTooOld: "git.versionTooOld"
        case .launchFailed: "git.launchFailed"
        case .failed: "git.failed"
        case .dubiousOwnership: "git.dubiousOwnership"
        case .notARepository: "git.notARepository"
        case .indexLocked: "git.indexLocked"
        case .missingObject: "git.missingObject"
        case .corrupt: "git.corrupt"
        case .timedOut: "git.timedOut"
        case .invalidObjectID: "git.invalidObjectID"
        case .badOutput: "git.badOutput"
        }
    }

    public var description: String {
        switch self {
        case .failed(let s, let e, let a): "\(code) status=\(s) args=\(a.joined(separator: " ")) stderr=\(e)"
        case .versionTooOld(let found, let required): "\(code) found=\(found) required=\(required)"
        case .dubiousOwnership(let path): "\(code) path=\(path ?? "?")"
        case .timedOut(let seconds): "\(code) after \(seconds)s"
        case .launchFailed(let m), .missingObject(let m), .corrupt(let m), .invalidObjectID(let m), .badOutput(let m):
            "\(code) \(m)"
        case .notFound, .notARepository, .indexLocked: code
        }
    }

    /// Turns a failed invocation into the most specific error. Messages are matched in the C
    /// locale, which `ProcessRunner` always sets.
    public static func classify(status: Int32, stderr: String, arguments: [String]) -> GitError {
        let e = stderr
        if e.contains("dubious ownership") {
            // "fatal: detected dubious ownership in repository at '/path'"
            var path: String?
            if let r = e.range(of: "repository at '"), let end = e[r.upperBound...].firstIndex(of: "'") {
                path = String(e[r.upperBound..<end])
            }
            return .dubiousOwnership(path: path)
        }
        if e.contains("not a git repository") { return .notARepository }
        if e.contains("index.lock") { return .indexLocked }
        // "error: inflate: data stream error" / "error: unable to unpack <oid> header" come before
        // "fatal: unable to read <oid>" when a loose object is damaged.
        if e.contains("bad object") || e.contains("corrupt") || e.contains("inflate:") || e.contains("unable to unpack") {
            return .corrupt(firstLine(e))
        }
        if e.contains("missing blob object") || e.contains("not a valid object name") || e.contains("Not a valid object name")
            || e.contains("could not get object info") || e.contains("unable to read")
            || e.contains(": bad file")
            || e.contains("lazy fetching disabled") || e.contains("promisor remote") {   // "fatal: git cat-file <oid>: bad file" for an unknown full name
            return .missingObject(firstLine(e))
        }
        return .failed(status: status, stderr: e, arguments: arguments)
    }

    /// Whether the error is about one object, so other files of the same diff may still read
    /// (§4.8: a local failure does not spread).
    public var isObjectLevel: Bool {
        switch self {
        case .missingObject, .corrupt: true
        default: false
        }
    }

    static func firstLine(_ s: String) -> String {
        String(s.split(separator: "\n", maxSplits: 1).first ?? "")
    }
}
