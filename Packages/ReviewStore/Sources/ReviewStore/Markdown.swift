import DiffCore
import Foundation

/// The wording of a Markdown export (M2-15). Each part is text with `{{name}}` placeholders;
/// the settings window lets the user change them (§7.7 "导出模板"). Markdown is for reading:
/// it carries no version and is not imported again.
public struct MarkdownTemplate: Codable, Hashable, Sendable {
    /// Top of the file. `{{repository}}`, `{{date}}`.
    public var document: String
    /// Each review. `{{title}}`, `{{status}}`, `{{viewed}}` (count), `{{threads}}` (count),
    /// `{{unresolved}}` (count).
    public var review: String
    /// Each file with comments. `{{path}}`.
    public var file: String
    /// Each thread. `{{lines}}`, `{{side}}`, `{{state}}`, `{{snippet}}` (a code block, or nothing).
    public var thread: String
    /// Each comment. `{{author}}`, `{{date}}`, `{{body}}` (already quoted with "> ").
    public var comment: String
    /// Status names by raw value (`approved`, `in_progress`, …).
    public var statusNames: [String: String]
    /// `{{side}}` for the old and the new side.
    public var oldSide: String
    public var newSide: String
    /// `{{state}}` for resolved and open threads.
    public var resolved: String
    public var open: String

    public init(document: String, review: String, file: String, thread: String, comment: String,
                statusNames: [String: String], oldSide: String, newSide: String, resolved: String, open: String) {
        self.document = document; self.review = review; self.file = file; self.thread = thread
        self.comment = comment; self.statusNames = statusNames; self.oldSide = oldSide; self.newSide = newSide
        self.resolved = resolved; self.open = open
    }

    /// The English default.
    public static let standard = MarkdownTemplate(
        document: "# Code review: {{repository}}\n\nExported {{date}}.\n",
        review: "## {{title}}\n\n**Status:** {{status}} · **Files viewed:** {{viewed}} · **Unresolved:** {{unresolved}} of {{threads}}\n",
        file: "### `{{path}}`\n",
        thread: "**Line {{lines}}** ({{side}}){{state}}\n\n{{snippet}}",
        comment: "> **{{author}}** · {{date}}\n>\n{{body}}\n",
        statusNames: ["unreviewed": "Unreviewed", "in_progress": "In progress", "approved": "Approved",
                      "changes_requested": "Changes requested"],
        oldSide: "old", newSide: "new", resolved: " · resolved", open: "")

    /// Replaces each `{{name}}` in one pass, so text put in is never read as a placeholder.
    public static func fill(_ template: String, _ values: [String: String]) -> String {
        var out = ""
        var rest = Substring(template)
        while let open = rest.range(of: "{{") {
            out += rest[..<open.lowerBound]
            let after = rest[open.upperBound...]
            guard let close = after.range(of: "}}") else { out += rest[open.lowerBound...]; return out }
            let name = String(after[..<close.lowerBound])
            if let v = values[name] { out += v } else { out += rest[open.lowerBound..<close.upperBound] }
            rest = after[close.upperBound...]
        }
        return out + rest
    }
}

/// Renders an export as Markdown, grouped by review and then by file (design plan §7.6).
public enum ReviewMarkdown {
    /// - Parameters:
    ///   - snippet: the commented lines for a thread, or nil to leave the code out.
    ///   - formatDate: how times are written.
    public static func render(_ e: ReviewExport, template t: MarkdownTemplate = .standard,
                              snippet: (ReviewExport.Review, ReviewExport.Thread) -> [String]? = { _, _ in nil },
                              formatDate: (Date) -> String = defaultDate) -> String {
        var out = MarkdownTemplate.fill(t.document, ["repository": e.repository.displayName, "date": formatDate(e.exportedAt)])
        for r in e.reviews {
            let unresolved = r.threads.filter { !$0.resolved }.count
            out += "\n" + MarkdownTemplate.fill(t.review, [
                "title": r.title, "status": t.statusNames[r.status.rawValue] ?? r.status.rawValue,
                "viewed": String(r.viewed.count), "threads": String(r.threads.count), "unresolved": String(unresolved),
            ])
            var paths: [String] = []
            var byPath: [String: [ReviewExport.Thread]] = [:]
            for th in r.threads {
                if byPath[th.path] == nil { paths.append(th.path) }
                byPath[th.path, default: []].append(th)
            }
            for p in paths {
                out += "\n" + MarkdownTemplate.fill(t.file, ["path": p])
                for th in byPath[p] ?? [] {
                    let lines = th.lineStart == th.lineEnd ? "\(th.lineEnd)" : "\(th.lineStart)–\(th.lineEnd)"
                    let code = snippet(r, th).map { codeBlock($0, path: p) } ?? ""
                    out += "\n" + MarkdownTemplate.fill(t.thread, [
                        "lines": lines, "side": th.side == "old" ? t.oldSide : t.newSide,
                        "state": th.resolved ? t.resolved : t.open, "snippet": code,
                    ])
                    for c in th.comments {
                        out += "\n" + MarkdownTemplate.fill(t.comment, [
                            "author": c.author, "date": formatDate(c.createdAt), "body": quote(c.body),
                        ])
                    }
                }
            }
        }
        return out
    }

    /// `2026-12-17 08:41 UTC`.
    public static func defaultDate(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd HH:mm 'UTC'"
        return f.string(from: d)
    }

    /// Every line of `text` quoted with "> ".
    static func quote(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { $0.isEmpty ? ">" : "> " + $0 }
            .joined(separator: "\n")
    }

    /// A fenced block longer than any run of backticks in the code, tagged with a language
    /// guessed from the file name.
    static func codeBlock(_ lines: [String], path: String) -> String {
        let body = lines.joined(separator: "\n")
        var longest = 0, run = 0
        for ch in body { if ch == "`" { run += 1; longest = max(longest, run) } else { run = 0 } }
        let fence = String(repeating: "`", count: max(3, longest + 1))
        let name = path.split(separator: "/").last.map(String.init) ?? path
        let ext = name.contains(".") ? (name.split(separator: ".").last.map { $0.lowercased() } ?? "") : ""
        let lang = languages[ext] ?? ext
        return "\(fence)\(lang)\n\(body)\n\(fence)\n"
    }

    static let languages = ["swift": "swift", "m": "objectivec", "h": "c", "c": "c", "cc": "cpp", "cpp": "cpp",
                            "js": "javascript", "ts": "typescript", "py": "python", "rb": "ruby", "rs": "rust",
                            "go": "go", "md": "markdown", "yml": "yaml", "sh": "bash", "kt": "kotlin"]
}
