import DiffCore
import Foundation
import ReviewStore

/// Suggested changes in comments (1.1-04, US-18): the patch that applies one, and a block to
/// start one from the commented lines.
extension CommitReview {
    /// Why a comment's suggestion can't be copied as a patch.
    public enum PatchProblem: Error, Hashable, Sendable {
        /// The comment holds no closed suggestion block.
        case noSuggestion
        /// The thread is on the old side; a suggestion changes the new version.
        case oldSide
        /// The file is not in this diff, or has no lines.
        case notInDiff
        /// A session comment whose lines changed since it was written.
        case outdated
        /// The suggestion can't be written in the file's encoding.
        case encoding
        /// The patch is not UTF-8, so it can't go on the clipboard as text.
        case notUTF8
        /// The suggestion is the same as the lines it would replace.
        case unchanged
    }

    /// The lines a thread is on now, in the new version of its file, or nil when it is outdated.
    func currentLines(_ t: ThreadRecord) -> ClosedRange<Int>? {
        guard let end = anchorLine(t) else { return nil }
        let start = max(1, end - abs(t.lineEnd - t.lineStart))
        return start...max(start, end)
    }

    /// A patch, ready for `git apply`, that makes the change a comment suggests to the lines its
    /// thread is on. It applies to the commit's version of the file (for a session, the head).
    public func suggestionPatch(thread id: ThreadID, comment: CommentRecord) async -> Result<String, PatchProblem> {
        guard let block = Suggestion.find(in: comment.bodyMd) else { return .failure(.noSuggestion) }
        guard let t = thread(id), t.side == .new else { return .failure(.oldSide) }
        guard let f = fileIndex(path: t.path, side: .new), !files[f].isBinary,
              let raw = files[f].raw, let oid = ObjectID(hex: raw.newOID), !oid.isZero,
              let data = try? await repo.backend.blob(oid) else { return .failure(.notInDiff) }
        guard let range = currentLines(t) else { return .failure(.outdated) }

        let detected = encoding(file: f)
        // Lines are split on the byte "\n", which only holds for encodings that write it so.
        guard "\n".data(using: detected.encoding).map({ [UInt8]($0) }) == [0x0A] else { return .failure(.encoding) }
        var lines: [[UInt8]] = []
        for line in block.lines {
            guard let d = line.data(using: detected.encoding, allowLossyConversion: false) else { return .failure(.encoding) }
            lines.append(Array(d))
        }
        let file = Array(data)
        // Replacing the first line keeps the byte order mark in front of the new first line.
        let bom = Array(file.prefix(detected.bomLength))
        if !bom.isEmpty, range.lowerBound == 1, !lines.isEmpty, !lines[0].starts(with: bom) {
            lines[0] = bom + lines[0]
        }
        guard let patch = Suggestion.patch(path: raw.newPath, file: file, range: range, replacement: lines) else {
            return .failure(range.upperBound > ContextExpansion.lines(of: file).count ? .outdated : .unchanged)
        }
        guard let text = String(bytes: patch, encoding: .utf8) else { return .failure(.notUTF8) }
        return .success(text)
    }

    /// True when a draft can start a suggestion: it is on the new side of a text file.
    public func canSuggest(_ draft: Draft) -> Bool {
        draft.side == .new && draft.file < files.count && !files[draft.file].isBinary
    }

    /// Adds a suggestion block holding the draft's lines to its text, for the reviewer to edit.
    public func insertSuggestion(_ id: ThreadID) async {
        guard let d = drafts[id], canSuggest(d), let text = await sideLines(d.file, .new),
              d.lines.lowerBound >= 1, d.lines.upperBound <= text.count else { return }
        var lines = text[(d.lines.lowerBound - 1)..<d.lines.upperBound].map { decodeLine($0, file: d.file) }
        // The byte order mark is not part of the text the reviewer edits.
        if d.lines.lowerBound == 1, lines.first?.hasPrefix("\u{FEFF}") == true { lines[0].removeFirst() }
        var body = drafts[id]?.text ?? ""
        if !body.isEmpty && !body.hasSuffix("\n") { body += "\n" }
        drafts[id]?.text = body + Suggestion.block(for: lines) + "\n"
    }
}
