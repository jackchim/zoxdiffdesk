import AppKit
import CoreText
import DiffCore

/// One line of diff text, laid out once and drawn many times (M1-11: the CTLine cache).
struct RenderedText {
    var line: CTLine
    /// Word-level highlights as x ranges from the start of the text.
    var emphasis: [ClosedRange<CGFloat>]
    /// Hits of "find in diff" as x ranges (M2-13).
    var found: [ClosedRange<CGFloat>] = []
    /// The hit ⌘G moved to, as an x range.
    var currentFound: ClosedRange<CGFloat>?
    /// Typographic width of the text.
    var width: CGFloat
    /// With word wrap on: the visual lines, each with its x range in `line`. Empty when the
    /// text is drawn on one line.
    var segments: [WrappedSegment] = []
}

/// One visual line of a wrapped diff line.
struct WrappedSegment {
    var line: CTLine
    /// Where this part starts and ends in the unwrapped line, so decorations can be shifted.
    var start: CGFloat
    var end: CGFloat
}

/// How many character cells each character of a line takes, for word wrap (design plan §8:
/// row heights come from these counts, so they need no text layout).
enum LineColumns: Equatable {
    /// Every character is one cell.
    case narrow(Int)
    /// Some characters are two cells (CJK, emoji) or none.
    case mixed([UInt8])

    /// Cells of one character: 2 for East Asian wide characters and emoji, 1 otherwise.
    static func width(_ ch: Character) -> UInt8 {
        guard let s = ch.unicodeScalars.first?.value else { return 1 }
        switch s {
        case 0x1100...0x115F, 0x2E80...0x303E, 0x3041...0x33FF, 0x3400...0x4DBF, 0x4E00...0x9FFF,
             0xA000...0xA4CF, 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFE30...0xFE4F, 0xFF00...0xFF60,
             0xFFE0...0xFFE6, 0x1F300...0x1F64F, 0x1F900...0x1F9FF, 0x20000...0x3FFFD:
            return 2
        default:
            return 1
        }
    }

    init(_ s: String) {
        var widths: [UInt8] = [], wide = false
        for ch in s {
            let w = Self.width(ch)
            if w != 1 { wide = true }
            widths.append(w)
        }
        self = wide ? .mixed(widths) : .narrow(widths.count)
    }

    /// The number of visual lines when each holds `columns` cells.
    func lineCount(columns: Int) -> Int {
        let n = max(columns, 1)
        switch self {
        case .narrow(let count): return max(1, (count + n - 1) / n)
        case .mixed(let widths): return max(1, Self.breaks(widths, columns: n).count)
        }
    }

    /// Character ranges of each visual line: a line breaks before the character that would
    /// pass `columns` cells. Every line holds at least one character.
    static func breaks(_ widths: [UInt8], columns: Int) -> [Range<Int>] {
        var out: [Range<Int>] = [], start = 0, used = 0
        for (i, w) in widths.enumerated() {
            if used + Int(w) > columns && i > start {
                out.append(start..<i)
                start = i
                used = 0
            }
            used += Int(w)
        }
        if start < widths.count || out.isEmpty { out.append(start..<widths.count) }
        return out
    }
}

/// Turns a line's bytes into a laid-out `CTLine` with syntax colours and word highlights.
///
/// Decorations are byte ranges into the line's UTF-8 text (contract C2). They are applied only
/// when the file is shown as UTF-8; a file shown in another encoding is drawn without them,
/// because the byte ranges would not line up with the decoded characters.
enum LineText {
    /// `line` cut to `room` points with a trailing "…" in the line's own font and colour, or
    /// `line` itself when it fits (visual spec: hunk headers never wrap).
    static func fitting(_ line: CTLine, width: CGFloat, room: CGFloat) -> CTLine {
        guard width > room, room > 0 else { return line }
        let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
        let attributes = runs.first.flatMap { CTRunGetAttributes($0) as? [NSAttributedString.Key: Any] } ?? [:]
        let token = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes))
        return CTLineCreateTruncatedLine(line, Double(room), .end, token) ?? line
    }

    /// The display string and, for each byte offset 0...count, its UTF-16 offset in it.
    struct Decoded {
        var string: String
        var utf16Offsets: [Int]?
    }

    /// Decodes `bytes` for display: tabs become spaces up to the next multiple of `tabWidth`,
    /// a trailing CR is dropped, and invalid UTF-8 shows as U+FFFD per byte.
    static func decode(_ bytes: ArraySlice<UInt8>, encoding: DetectedEncoding, tabWidth: Int) -> Decoded {
        var b = bytes
        if b.last == 0x0D { b = b.dropLast() }
        guard encoding.encoding == .utf8 else {
            // A BOM is only at the start of the file, never of each line.
            let s = TextDecoding.decode(b, as: DetectedEncoding(encoding: encoding.encoding, source: encoding.source))
            return Decoded(string: expandTabs(s, tabWidth), utf16Offsets: nil)
        }
        var out = String.UnicodeScalarView()
        var offsets = [Int](repeating: 0, count: b.count + 1)
        var u16 = 0, column = 0
        var i = b.startIndex
        while i < b.endIndex {
            let start = i
            let (scalar, length) = decodeScalar(b, at: i)
            if scalar == "\t" {
                let n = tabWidth - column % tabWidth
                for _ in 0..<n { out.append(" ") }
                u16 += n; column += n
            } else {
                out.append(scalar)
                u16 += scalar.utf16.count; column += 1
            }
            i += length
            for k in (start - b.startIndex + 1)...(i - b.startIndex) { offsets[k] = u16 }
        }
        return Decoded(string: String(out), utf16Offsets: offsets)
    }

    /// One scalar from UTF-8 bytes; an invalid or truncated sequence yields U+FFFD for one byte.
    static func decodeScalar(_ b: ArraySlice<UInt8>, at i: Int) -> (Unicode.Scalar, Int) {
        let c0 = b[i]
        let replacement: Unicode.Scalar = "\u{FFFD}"
        if c0 < 0x80 { return (Unicode.Scalar(c0), 1) }
        let length: Int, initial: UInt32
        switch c0 {
        case 0xC2...0xDF: length = 2; initial = UInt32(c0 & 0x1F)
        case 0xE0...0xEF: length = 3; initial = UInt32(c0 & 0x0F)
        case 0xF0...0xF4: length = 4; initial = UInt32(c0 & 0x07)
        default: return (replacement, 1)
        }
        guard i + length <= b.endIndex else { return (replacement, 1) }
        var v = initial
        for k in 1..<length {
            let c = b[i + k]
            guard c & 0xC0 == 0x80 else { return (replacement, 1) }
            v = v << 6 | UInt32(c & 0x3F)
        }
        let minimum: UInt32 = length == 2 ? 0x80 : length == 3 ? 0x800 : 0x10000
        guard v >= minimum, let s = Unicode.Scalar(v) else { return (replacement, 1) }
        return (s, length)
    }

    static func expandTabs(_ s: String, _ tabWidth: Int) -> String {
        guard s.contains("\t") else { return s }
        var out = "", column = 0
        for ch in s {
            if ch == "\t" {
                let n = tabWidth - column % tabWidth
                out += String(repeating: " ", count: n); column += n
            } else {
                out.append(ch); column += 1
            }
        }
        return out
    }

    /// Lays out one line.
    /// Lines longer than this many characters are drawn cut short (design plan §4.8, "超长行"):
    /// the same limit at which word highlighting is skipped (`WordDiff.maxCharacters`).
    static let maxDisplayedCharacters = WordDiff.maxCharacters

    /// The first `maxDisplayedCharacters` characters of `s` and how many were left out.
    static func truncated(_ s: String) -> (shown: String, hidden: Int) {
        let scalars = s.unicodeScalars
        guard scalars.count > maxDisplayedCharacters else { return (s, 0) }
        let cut = scalars.index(scalars.startIndex, offsetBy: maxDisplayedCharacters)
        return (String(scalars[..<cut]), scalars.count - maxDisplayedCharacters)
    }

    /// The note after a line cut short.
    static func hiddenNote(_ hidden: Int) -> String { " " + L("… %d more characters", hidden) }

    /// The text drawn for a line, the note after a cut included, as word wrap counts it.
    static func columns(_ bytes: ArraySlice<UInt8>, encoding: DetectedEncoding, tabWidth: Int) -> LineColumns {
        let (shown, hidden) = truncated(decode(bytes, encoding: encoding, tabWidth: tabWidth).string)
        return LineColumns(hidden > 0 ? shown + hiddenNote(hidden) : shown)
    }

    /// `wrapColumns` turns word wrap on, with that many character cells per visual line.
    static func render(_ bytes: ArraySlice<UInt8>, encoding: DetectedEncoding, decorations: LineDecorations,
                       font: NSFont, color: NSColor, syntax: SyntaxPalette?, tabWidth: Int,
                       wrapColumns: Int? = nil) -> RenderedText {
        let decoded = decode(bytes, encoding: encoding, tabWidth: tabWidth)
        let (shown, hidden) = truncated(decoded.string)
        let text = NSMutableAttributedString(string: shown, attributes: [.font: font, .foregroundColor: color])
        // Decorations past the cut are dropped by `range` below, which checks against this length.
        let length = (shown as NSString).length
        func range(_ r: Range<Int>) -> NSRange? {
            guard let map = decoded.utf16Offsets else { return nil }
            let lo = map[min(max(r.lowerBound, 0), map.count - 1)]
            let hi = map[min(max(r.upperBound, 0), map.count - 1)]
            guard lo < hi, hi <= length else { return nil }
            return NSRange(location: lo, length: hi - lo)
        }
        if let syntax {
            for span in decorations.syntax {
                if let c = syntax.color(for: span.token), let r = range(span.range) {
                    text.addAttribute(.foregroundColor, value: c.nsColor, range: r)
                }
            }
        }
        if hidden > 0 {
            text.append(NSAttributedString(string: hiddenNote(hidden),
                                           attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor]))
        }
        let line = CTLineCreateWithAttributedString(text)
        func span(_ e: Range<Int>) -> ClosedRange<CGFloat>? {
            guard let r = range(e) else { return nil }
            let x0 = CTLineGetOffsetForStringIndex(line, r.location, nil)
            let x1 = CTLineGetOffsetForStringIndex(line, r.location + r.length, nil)
            return x1 > x0 ? x0...x1 : nil
        }
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        var out = RenderedText(line: line, emphasis: decorations.emphasis.compactMap(span),
                               found: decorations.found.compactMap(span), currentFound: decorations.currentFound.flatMap(span),
                               width: width)
        if let wrapColumns { out.segments = wrap(text, line: line, columns: wrapColumns) }
        return out
    }

    /// Splits laid-out text into visual lines of `columns` cells; empty when it fits on one.
    static func wrap(_ text: NSAttributedString, line: CTLine, columns: Int) -> [WrappedSegment] {
        let string = text.string
        let widths = string.map(LineColumns.width)
        let parts = LineColumns.breaks(widths, columns: max(columns, 1))
        guard parts.count > 1 else { return [] }
        // Character offsets to UTF-16 offsets.
        var utf16: [Int] = [0]
        utf16.reserveCapacity(widths.count + 1)
        for ch in string { utf16.append((utf16.last ?? 0) + ch.utf16.count) }
        return parts.map { r in
            let lo = utf16[r.lowerBound], hi = utf16[r.upperBound]
            let sub = CTLineCreateWithAttributedString(text.attributedSubstring(from: NSRange(location: lo, length: hi - lo)))
            return WrappedSegment(line: sub, start: CTLineGetOffsetForStringIndex(line, lo, nil),
                                  end: CTLineGetOffsetForStringIndex(line, hi, nil))
        }
    }

    /// Lays out plain text in one colour.
    static func plain(_ s: String, font: NSFont, color: NSColor) -> RenderedText {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color]))
        return RenderedText(line: line, emphasis: [], width: CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)))
    }
}
