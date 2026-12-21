// Contract C2 (design plan §5.2, §13 "接口契约"): the row model the diff table renders and the
// format of syntax and word-level highlight ranges. Frozen at M1-01; only additive changes
// (new optional fields, new enum cases with a rendering example) after the freeze.

/// Points at one line of one hunk of one file in a `[FileDiff]`.
/// Rows hold indices, not copies: `DiffLine` text lives in its file's byte storage.
public struct LineRef: Hashable, Sendable {
    public var file: Int
    public var hunk: Int
    public var line: Int
    public init(file: Int, hunk: Int, line: Int) { self.file = file; self.hunk = hunk; self.line = line }
}

/// Lines hidden between hunks (or before the first hunk) that the user can expand.
/// Ranges are 1-based line numbers, half-open, on each side; both have the same length.
public struct LineGap: Hashable, Sendable {
    /// The hunk this gap sits above.
    public var beforeHunk: Int
    public var old: Range<Int>
    public var new: Range<Int>
    public var count: Int { new.count }
    public init(beforeHunk: Int, old: Range<Int>, new: Range<Int>) {
        self.beforeHunk = beforeHunk; self.old = old; self.new = new
    }
}

/// Why a file shows one explanatory row instead of lines.
public enum Placeholder: Hashable, Sendable {
    case binary
    /// Mode change, pure rename or other change without content lines.
    case noContentChange
    /// More lines than the display limit; the user can load it anyway.
    case tooLarge(lines: Int)
    /// Collapsed by the user.
    case collapsed
    /// Collapsed because it is marked viewed.
    case viewed
    /// A Git LFS pointer file on every side it has (1.1-01): shown as the object's size and id.
    /// Rendering: "Git LFS object · 1.2 MB → 1.5 MB · sha256 1a2b3c4d → 5e6f7a8b [Show pointer]".
    case lfsPointer(old: LFSPointer?, new: LFSPointer?)
    /// A submodule's recorded commit changed (1.1-02). Rendering: "Submodule · 1a2b3c4 → 5e6f7a8
    /// · 3 new commits", then one line per commit, "+ subject" or "− subject" for a rewind.
    case submodule(SubmoduleChange)
}

/// Which side of a diff a line number belongs to.
public enum DiffSide: String, Hashable, Sendable, Codable {
    case old, new
}

/// Review thread identifier (the `thread.id` primary key of contract C3).
public typealias ThreadID = Int64

/// Where a review thread is shown: below the row that displays `line` on `side` of `file`.
public struct ThreadAnchor: Hashable, Sendable {
    public var file: Int
    public var side: DiffSide
    /// The thread's last line (`line_end` in C3); the thread row follows it.
    public var line: Int
    public init(file: Int, side: DiffSide, line: Int) { self.file = file; self.side = side; self.line = line }
}

/// One row of the diff table (design plan §5.2). Unified and split view share the same
/// `[FileDiff]`; switching view rebuilds rows only, without calling git.
public enum DisplayRow: Hashable, Sendable, Identifiable {
    case fileHeader(file: Int)
    case hunkHeader(file: Int, hunk: Int)
    /// "Expand 20 lines / all" control for hidden lines.
    case expander(file: Int, gap: LineGap)
    case unified(LineRef)
    /// Split view: deletions on the left, additions on the right, context on both sides.
    case split(file: Int, left: LineRef?, right: LineRef?)
    case thread(ThreadID)
    case placeholder(file: Int, reason: Placeholder)

    public var id: DisplayRow { self }

    /// The file this row belongs to, or nil for thread rows.
    public var file: Int? {
        switch self {
        case .fileHeader(let f), .hunkHeader(let f, _), .expander(let f, _),
             .split(let f, _, _), .placeholder(let f, _): f
        case .unified(let r): r.file
        case .thread: nil
        }
    }

    /// Stable reuse identifier for table cell views.
    public var reuseKind: String {
        switch self {
        case .fileHeader: "file"
        case .hunkHeader: "hunk"
        case .expander: "expander"
        case .unified: "unified"
        case .split: "split"
        case .thread: "thread"
        case .placeholder: "placeholder"
        }
    }
}

// MARK: - Highlight format

/// Syntax token classes produced by the highlighter (M1-07). The theme maps each to a colour.
public enum TokenKind: UInt8, Hashable, Sendable, CaseIterable, Codable {
    case plain, keyword, string, comment, number, type, function, variable, constant,
         `operator`, punctuation, property, tag, attribute, escape, label
}

/// A highlighted range inside one line's text.
///
/// `range` is in **UTF-8 byte offsets relative to the start of the line text** (after the
/// `+`/`-`/` ` prefix), because `DiffLine` text is a byte range of `FileDiff.storage`. The
/// renderer converts to UTF-16 when it builds the attributed string. Ranges are sorted and do
/// not overlap.
public struct HighlightSpan: Hashable, Sendable {
    public var range: Range<Int>
    public var token: TokenKind
    public init(_ range: Range<Int>, _ token: TokenKind) { self.range = range; self.token = token }
}

/// Everything drawn on top of one line's plain text. Produced asynchronously: rows render
/// plain first and repaint when decorations arrive (M1-17), so both lists may be empty.
public struct LineDecorations: Hashable, Sendable {
    /// Syntax colouring (M1-07).
    public var syntax: [HighlightSpan]
    /// Word-level emphasis (M1-08), same offset convention as `HighlightSpan.range`.
    public var emphasis: [Range<Int>]
    /// Hits of "find in diff" (M2-13), same offset convention; empty when nothing is searched.
    public var found: [Range<Int>]
    /// The hit that ⌘G last moved to, when it is on this line; also listed in `found`.
    public var currentFound: Range<Int>?
    public init(syntax: [HighlightSpan] = [], emphasis: [Range<Int>] = [], found: [Range<Int>] = [],
                currentFound: Range<Int>? = nil) {
        self.syntax = syntax; self.emphasis = emphasis; self.found = found; self.currentFound = currentFound
    }
    public static let none = LineDecorations()
}

// MARK: - Builder

/// Flattens `[FileDiff]` into display rows (M1-05 performance target: 10k rows in < 5 ms).
public struct DisplayRowBuilder: Sendable {
    public enum Layout: Hashable, Sendable { case unified, split }

    public var layout: Layout
    /// Files collapsed by the user.
    public var collapsed: Set<Int>
    /// Files collapsed because they are marked viewed.
    public var viewed: Set<Int>
    /// Files with more lines than this show `.placeholder(.tooLarge)` unless in `forceShow`.
    public var maxLinesPerFile: Int
    public var forceShow: Set<Int>
    /// Thread rows to insert, keyed by anchor, in display order.
    public var threads: [ThreadAnchor: [ThreadID]]
    /// Submodule histories read so far, by file index (1.1-02); a gitlink without one shows its
    /// two commits only.
    public var submoduleLogs: [Int: SubmoduleLog]
    /// Files whose LFS pointer or gitlink is shown as its text lines instead of a summary.
    public var pointerText: Set<Int>

    public init(layout: Layout = .unified, collapsed: Set<Int> = [], viewed: Set<Int> = [],
                maxLinesPerFile: Int = 20_000, forceShow: Set<Int> = [],
                threads: [ThreadAnchor: [ThreadID]] = [:], submoduleLogs: [Int: SubmoduleLog] = [:],
                pointerText: Set<Int> = []) {
        self.layout = layout; self.collapsed = collapsed; self.viewed = viewed
        self.maxLinesPerFile = maxLinesPerFile; self.forceShow = forceShow; self.threads = threads
        self.submoduleLogs = submoduleLogs; self.pointerText = pointerText
    }

    public func rows(for files: [FileDiff]) -> [DisplayRow] {
        var out: [DisplayRow] = []
        out.reserveCapacity(files.reduce(0) { $0 + 2 + $1.hunks.reduce(0) { $0 + 2 + $1.lines.count } })
        // A pointer or gitlink with comments on its lines keeps its lines, so the comments show.
        let commented = Set(threads.keys.map(\.file))
        for (f, file) in files.enumerated() {
            out.append(.fileHeader(file: f))
            if collapsed.contains(f) { out.append(.placeholder(file: f, reason: .collapsed)); continue }
            if viewed.contains(f) { out.append(.placeholder(file: f, reason: .viewed)); continue }
            // LFS pointers and gitlinks show a summary unless their text was asked for (1.1-01, 1.1-02).
            if !pointerText.contains(f), !commented.contains(f) {
                if var change = file.submoduleChange {
                    change.log = submoduleLogs[f]
                    out.append(.placeholder(file: f, reason: .submodule(change))); continue
                }
                if let p = file.lfsPointers {
                    out.append(.placeholder(file: f, reason: .lfsPointer(old: p.old, new: p.new))); continue
                }
            }
            if file.isBinary { out.append(.placeholder(file: f, reason: .binary)); continue }
            if file.hunks.isEmpty { out.append(.placeholder(file: f, reason: .noContentChange)); continue }
            let lineCount = file.lineCount
            // A deferred file has no lines to show until it is loaded.
            if (lineCount > maxLinesPerFile && !forceShow.contains(f)) || file.deferred != nil {
                out.append(.placeholder(file: f, reason: .tooLarge(lines: lineCount))); continue
            }
            var oldEnd = 1, newEnd = 1   // first line number after the previous hunk
            for (h, hunk) in file.hunks.enumerated() {
                let oldStart = hunk.oldCount == 0 ? hunk.oldStart + 1 : hunk.oldStart
                let newStart = hunk.newCount == 0 ? hunk.newStart + 1 : hunk.newStart
                let hidden = min(oldStart - oldEnd, newStart - newEnd)
                if hidden > 0 {
                    out.append(.expander(file: f, gap: LineGap(beforeHunk: h,
                        old: (oldStart - hidden)..<oldStart, new: (newStart - hidden)..<newStart)))
                }
                out.append(.hunkHeader(file: f, hunk: h))
                switch layout {
                case .unified: appendUnified(file: f, hunk: h, hunk, to: &out)
                case .split: appendSplit(file: f, hunk: h, hunk, to: &out)
                }
                oldEnd = oldStart + hunk.oldCount
                newEnd = newStart + hunk.newCount
            }
        }
        return out
    }

    /// Thread rows follow the line they end on: new-side anchors for additions and context,
    /// old-side anchors for deletions and context.
    private func appendThreads(file: Int, _ line: DiffLine, to out: inout [DisplayRow]) {
        guard !threads.isEmpty else { return }
        if let n = line.newNumber, let ids = threads[ThreadAnchor(file: file, side: .new, line: n)] {
            out.append(contentsOf: ids.map(DisplayRow.thread))
        }
        if let o = line.oldNumber, let ids = threads[ThreadAnchor(file: file, side: .old, line: o)] {
            out.append(contentsOf: ids.map(DisplayRow.thread))
        }
    }

    private func appendUnified(file f: Int, hunk h: Int, _ hunk: Hunk, to out: inout [DisplayRow]) {
        for (l, line) in hunk.lines.enumerated() {
            out.append(.unified(LineRef(file: f, hunk: h, line: l)))
            appendThreads(file: f, line, to: &out)
        }
    }

    /// Pairs each run of deletions with the run of additions that follows it.
    private func appendSplit(file f: Int, hunk h: Int, _ hunk: Hunk, to out: inout [DisplayRow]) {
        var dels: [Int] = [], adds: [Int] = []
        func flush() {
            for i in 0..<max(dels.count, adds.count) {
                let left = i < dels.count ? LineRef(file: f, hunk: h, line: dels[i]) : nil
                let right = i < adds.count ? LineRef(file: f, hunk: h, line: adds[i]) : nil
                out.append(.split(file: f, left: left, right: right))
                if let r = right { appendThreads(file: f, hunk.lines[r.line], to: &out) }
                if let l = left { appendThreads(file: f, hunk.lines[l.line], to: &out) }
            }
            dels.removeAll(keepingCapacity: true); adds.removeAll(keepingCapacity: true)
        }
        for (l, line) in hunk.lines.enumerated() {
            switch line.kind {
            case .deletion: if !adds.isEmpty { flush() }; dels.append(l)
            case .addition: adds.append(l)
            case .context:
                flush()
                let r = LineRef(file: f, hunk: h, line: l)
                out.append(.split(file: f, left: r, right: r))
                appendThreads(file: f, line, to: &out)
            }
        }
        flush()
    }
}
