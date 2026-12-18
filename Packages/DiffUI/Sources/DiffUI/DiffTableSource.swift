import DiffCore
import SwiftUI

/// Something the user did in the diff (design plan §7.5).
public enum DiffAction: Hashable, Sendable {
    /// Reveal hidden lines between hunks (US-06).
    case expand(file: Int, gap: LineGap, direction: ContextExpansion.Direction)
    /// Fold or unfold a file (US-06, Space).
    case toggleCollapsed(file: Int)
    /// Mark or unmark a file as viewed (US-08, V).
    case toggleViewed(file: Int)
    /// Show a viewed file without unmarking it.
    case peek(file: Int)
    /// Render a file that is over the size limit.
    case showLarge(file: Int)
    /// Start a comment on one or more lines of one side (US-07).
    case comment(file: Int, side: DiffSide, lines: ClosedRange<Int>)
    /// Pick a text encoding for one file; nil goes back to automatic detection (M1-27).
    case setEncoding(file: Int, id: String?)
    /// Show an LFS pointer's or a gitlink's text lines instead of its summary (1.1-01, 1.1-02).
    case showPointerText(file: Int)
    /// Open the before/after comparison of a changed image (1.1-07).
    case compareImages(file: Int)
}

/// What a file header shows.
public struct FileHeaderInfo: Hashable, Sendable {
    public var path: String
    /// Set for renames and copies.
    public var oldPath: String?
    /// Status letter (A, D, M, R …).
    public var status: Character?
    /// Similarity for renames and copies, in percent.
    public var similarity: Int?
    public var additions: Int
    public var deletions: Int
    public var isBinary: Bool
    /// "100644 → 100755" when the mode changed.
    public var modeChange: String?
    public var viewed: Bool
    public var collapsed: Bool
    /// The encoding the text is shown in.
    public var encodingName: String
    /// The user's choice for this file, or nil for automatic detection.
    public var encodingChoice: String?
    /// The detected encoding is a guess ("编码未知").
    public var encodingUnknown: Bool
    /// A lock file or a `linguist-generated` file, folded by default (M2-06).
    public var isGenerated: Bool
    /// A changed image whose versions can be compared (1.1-07).
    public var isImage: Bool

    public init(path: String, oldPath: String? = nil, status: Character? = nil, similarity: Int? = nil,
                additions: Int = 0, deletions: Int = 0, isBinary: Bool = false, modeChange: String? = nil,
                viewed: Bool = false, collapsed: Bool = false, encodingName: String = "UTF-8",
                encodingChoice: String? = nil, encodingUnknown: Bool = false, isGenerated: Bool = false, isImage: Bool = false) {
        self.path = path; self.oldPath = oldPath; self.status = status; self.similarity = similarity
        self.additions = additions; self.deletions = deletions; self.isBinary = isBinary
        self.modeChange = modeChange; self.viewed = viewed; self.collapsed = collapsed
        self.encodingName = encodingName; self.encodingChoice = encodingChoice; self.encodingUnknown = encodingUnknown
        self.isGenerated = isGenerated; self.isImage = isImage
    }
}

/// The data behind a `DiffTableView`. AppFeature's review model implements it; the table
/// only reads, and reports what the user did through `perform`.
@MainActor
public protocol DiffTableSource: AnyObject {
    /// Files as currently shown (with any expanded context).
    var diffFiles: [FileDiff] { get }
    /// Rows for the current layout, collapse and viewed state.
    var diffRows: [DisplayRow] { get }
    /// Syntax and word highlights for one line; empty until they are ready.
    func decorations(for ref: LineRef) -> LineDecorations
    /// Changes whenever the decorations of `file` change, so cached text is redrawn.
    func decorationsVersion(file: Int) -> Int
    /// The encoding a file's text is decoded with.
    func encoding(file: Int) -> DetectedEncoding
    func header(file: Int) -> FileHeaderInfo
    /// The inline view for a comment thread (or a draft, for negative ids).
    func threadView(_ id: ThreadID) -> AnyView
    /// Changes whenever a thread's height may change.
    func threadVersion(_ id: ThreadID) -> Int
    func perform(_ action: DiffAction)
    /// The first row at the top of the visible area, for "current file" and hunk navigation.
    func didScroll(topRow: Int)
}

/// A request to scroll a row to the top of the diff. `token` makes repeated requests for the
/// same row distinct.
public struct DiffScrollRequest: Hashable, Sendable {
    public var row: Int
    public var token: Int
    public init(row: Int, token: Int) { self.row = row; self.token = token }
}
