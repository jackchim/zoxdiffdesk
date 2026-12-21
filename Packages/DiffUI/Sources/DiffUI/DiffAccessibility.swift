import AppKit
import DiffCore

/// What VoiceOver reads for each diff row (M3-06, design plan §2 "可访问性": line numbers,
/// change type and comments). The table draws its lines with Core Text, so without these the
/// rows would be silent.
enum DiffAccessibility {
    /// Longest line text read out; longer lines end with "…".
    static let maxText = 300

    /// One side of a line as read out, such as "Line 12, added: let a = 1".
    static func side(_ kind: DiffLine.Kind, number: Int?, text: String, split: DiffSide? = nil) -> String {
        let what: String
        switch kind {
        case .addition: what = L("added")
        case .deletion: what = L("deleted")
        case .context: what = L("unchanged")
        }
        let shown = text.count > maxText ? String(text.prefix(maxText)) + "…" : text
        let body = shown.trimmingCharacters(in: .whitespaces).isEmpty ? L("blank line") : shown
        let place: String
        switch (split, number) {
        case (.old?, let n?): place = L("Old line %d", n)
        case (.new?, let n?): place = L("New line %d", n)
        case (nil, let n?): place = L("Line %d", n)
        case (_, nil): place = L("Line")
        }
        return L("%@, %@: %@", place, what, body)
    }

    /// A unified row. A deleted line is numbered on the old side, every other line on the new.
    static func unified(_ line: DiffLine, text: String, comments: Int) -> String {
        let number = line.kind == .deletion ? line.oldNumber : line.newNumber
        return withComments(side(line.kind, number: number, text: text), comments)
    }

    /// A split row: the old half, then the new half; a missing half is not read.
    static func split(old: (DiffLine, String)?, new: (DiffLine, String)?, comments: Int) -> String {
        var parts: [String] = []
        if let o = old { parts.append(side(o.0.kind, number: o.0.oldNumber, text: o.1, split: .old)) }
        // A context line appears on both halves; read it once.
        if let n = new, !(n.0.kind == .context && old?.0.kind == .context) {
            parts.append(side(n.0.kind, number: n.0.newNumber, text: n.1, split: .new))
        }
        return withComments(parts.joined(separator: "; "), comments)
    }

    /// A hunk header, such as "Changes at old line 10, new line 12: func load()".
    static func hunk(_ h: Hunk, section: String) -> String {
        let place = L("Changes at old line %d, new line %d", h.oldStart, h.newStart)
        let s = section.trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? place : place + ": " + s
    }

    static func withComments(_ label: String, _ count: Int) -> String {
        switch count {
        case 0: label
        case 1: label + ", " + L("1 comment")
        default: label + ", " + L("%d comments", count)
        }
    }
}
