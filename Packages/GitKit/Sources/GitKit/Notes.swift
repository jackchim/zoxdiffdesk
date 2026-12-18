import DiffCore
import Foundation

/// Why a note was not read or written (1.1-06).
public enum NotesError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The note is larger than the caller allows; it was not read.
    case tooLarge(bytes: Int, limit: Int)
    /// git has no name and email to put on the notes commit; nothing was written.
    case noIdentity

    /// A stable code for the log and the error table.
    public var code: String {
        switch self {
        case .tooLarge: "notes.tooLarge"
        case .noIdentity: "notes.noIdentity"
        }
    }

    public var description: String {
        switch self {
        case .tooLarge(let b, let l): "\(code) bytes=\(b) limit=\(l)"
        case .noIdentity: code
        }
    }
}

/// Reviews kept in `git notes` (1.1-06, US-15b). A separate protocol, so contract C1 stays as
/// it is. Writing a note is one of the two places the app writes to a repository (the other is
/// staging); it never touches the working tree, the index or a branch, only the notes ref.
public protocol NotesGitBackend: GitBackend {
    /// The note on `commit` under `ref`, or nil when there is none.
    /// - Throws: `NotesError.tooLarge` when the note is over `limit` bytes.
    func note(ref: String, on commit: ObjectID, limit: Int) async throws -> Data?
    /// Puts `data` on `commit` under `ref`, replacing a note already there. The bytes are
    /// stored exactly as given.
    func setNote(ref: String, on commit: ObjectID, data: Data) async throws
}

extension CLIGitBackend: NotesGitBackend {
    /// The notes ref the app uses.
    public static let notesRef = "refs/notes/zoxdiffdesk"

    /// Refs are fixed in code; this keeps a bad one from being read as an option or a pattern.
    static func checkNotesRef(_ ref: String) throws {
        let ok = ref.hasPrefix("refs/notes/") && ref.unicodeScalars.allSatisfy {
            ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "/" || $0 == "-" || $0 == "_"
        } && !ref.contains("//") && !ref.hasSuffix("/")
        if !ok { throw GitError.invalidObjectID(ref) }
    }

    public func note(ref: String, on commit: ObjectID, limit: Int) async throws -> Data? {
        try Self.checkNotesRef(ref)
        // `notes list <commit>` exits 1 when there is no note (or no notes ref at all).
        let listed = try await runner.runStatus(["notes", "--ref=\(ref)", "list", commit.hex])
        guard listed.status == 0 else { return nil }
        let hex = String(decoding: listed.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let blob = ObjectID(hex: hex) else { throw GitError.badOutput("notes list: \(hex)") }
        let sizeText = String(decoding: try await runner.run(["cat-file", "-s", blob.hex]), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let size = Int(sizeText) else { throw GitError.badOutput("cat-file -s: \(sizeText)") }
        guard size <= limit else { throw NotesError.tooLarge(bytes: size, limit: limit) }
        return try await runner.run(["cat-file", "blob", blob.hex])
    }

    public func setNote(ref: String, on commit: ObjectID, data: Data) async throws {
        try Self.checkNotesRef(ref)
        // The blob is written first and attached with -C, which keeps its bytes; -F would run
        // git's message clean-up over them.
        let out = try await runner.run(["hash-object", "-w", "--no-filters", "--stdin"], input: .data(data))
        let hex = String(decoding: out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let blob = ObjectID(hex: hex) else { throw GitError.badOutput("hash-object: \(hex)") }
        let r = try await runner.runStatus(["notes", "--ref=\(ref)", "add", "-f", "-C", blob.hex, commit.hex])
        guard r.status == 0 else {
            if r.stderr.contains("Author identity unknown") || r.stderr.contains("empty ident")
                || r.stderr.contains("unable to auto-detect email") || r.stderr.contains("no email was given") {
                throw NotesError.noIdentity
            }
            throw GitError.failed(status: r.status, stderr: r.stderr,
                                  arguments: ["notes", "--ref=\(ref)", "add", "-f", "-C", blob.hex, commit.hex])
        }
    }
}
