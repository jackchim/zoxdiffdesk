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
}

/// Turns a line's bytes into a laid-out `CTLine` with syntax colours and word highlights.
///
/// Decorations are byte ranges into the line's UTF-8 text (contract C2). They are applied only
/// when the file is shown as UTF-8; a file shown in another encoding is drawn without them,
/// because the byte ranges would not line up with the decoded characters.
enum LineText {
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

    static func render(_ bytes: ArraySlice<UInt8>, encoding: DetectedEncoding, decorations: LineDecorations,
                       font: NSFont, color: NSColor, syntax: SyntaxPalette?, tabWidth: Int) -> RenderedText {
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
            text.append(NSAttributedString(string: " " + L("… %d more characters", hidden),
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
        return RenderedText(line: line, emphasis: decorations.emphasis.compactMap(span),
                            found: decorations.found.compactMap(span), currentFound: decorations.currentFound.flatMap(span),
                            width: width)
    }

    /// Lays out plain text in one colour.
    static func plain(_ s: String, font: NSFont, color: NSColor) -> RenderedText {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color]))
        return RenderedText(line: line, emphasis: [], width: CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)))
    }
}
