import Foundation
import AppKit
import CoreText
import Testing
import DiffCore
@testable import DiffUI

struct DiffUITests {
    @Test func rowsFlattenFilesHunksAndLines() throws {
        let patch = Array("diff --git a/a b/a\n--- a/a\n+++ b/a\n@@ -1,2 +1,2 @@\n x\n-y\n+z\n@@ -9 +9 @@\n-p\n+q\ndiff --git a/bin b/bin\nBinary files a/bin and b/bin differ\n".utf8)
        let files = try DiffStreamParser.parse(patch).files
        let rows = DisplayRowBuilder().rows(for: files)
        // file, hunk, 3 lines, expander (lines 3-8), hunk, 2 lines; binary: header + placeholder
        #expect(rows.count == 1 + 1 + 3 + 1 + 1 + 2 + 1 + 1)
        #expect(rows.first == .fileHeader(file: 0))
        #expect(rows.last == .placeholder(file: 1, reason: .binary))
        #expect(DisplayRowBuilder(collapsed: [0]).rows(for: files).count == 4)
    }

    /// M2-23 row "超大文件或超长行": a line over 1,000 characters is drawn cut short, with the
    /// rest counted, and gets no word highlighting.
    @Test func longLinesAreCutShort() {
        let long = String(repeating: "ab", count: 2_500)
        let (shown, hidden) = LineText.truncated(long)
        #expect(shown.unicodeScalars.count == LineText.maxDisplayedCharacters && hidden == 4_000)
        #expect(LineText.truncated("short").hidden == 0)
        let rendered = LineText.render(ArraySlice(Array(long.utf8)), encoding: DetectedEncoding(encoding: .utf8, source: .utf8),
                                       decorations: LineDecorations(), font: .monospacedSystemFont(ofSize: 12, weight: .regular),
                                       color: .textColor, syntax: nil, tabWidth: 4)
        let plain = LineText.plain(shown, font: .monospacedSystemFont(ofSize: 12, weight: .regular), color: .textColor)
        #expect(rendered.width > plain.width && rendered.width < plain.width * 1.2)
        let other = String(repeating: "ab", count: 2_499) + "zz"
        #expect(WordDiff.compare(Array(long.utf8), Array(other.utf8)) == .none)
    }

    /// Word wrap: wide characters take two cells, a line breaks before the cell that would not
    /// fit, and row heights come from the same counts as the drawn lines.
    @Test func wordWrapBreaks() {
        #expect(LineColumns("abc") == .narrow(3))
        #expect(LineColumns("abc").lineCount(columns: 2) == 2)
        #expect(LineColumns("").lineCount(columns: 10) == 1)
        #expect(LineColumns("中文ab") == .mixed([2, 2, 1, 1]))
        #expect(LineColumns.breaks([2, 2, 1, 1], columns: 3) == [0..<1, 1..<3, 3..<4])
        #expect(LineColumns.breaks([2], columns: 1) == [0..<1])          // too wide still gets a line
        let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let enc = DetectedEncoding(encoding: .utf8, source: .utf8)
        let text = String(repeating: "a", count: 25)
        let bytes = ArraySlice(Array(text.utf8))
        let wrapped = LineText.render(bytes, encoding: enc, decorations: LineDecorations(), font: font,
                                      color: .textColor, syntax: nil, tabWidth: 4, wrapColumns: 10)
        #expect(wrapped.segments.count == LineText.columns(bytes, encoding: enc, tabWidth: 4).lineCount(columns: 10))
        #expect(wrapped.segments.count == 3)
        #expect(wrapped.segments.first?.start == 0)
        #expect(zip(wrapped.segments, wrapped.segments.dropFirst()).allSatisfy { $0.end == $1.start })
        let fits = LineText.render(bytes, encoding: enc, decorations: LineDecorations(), font: font,
                                   color: .textColor, syntax: nil, tabWidth: 4, wrapColumns: 40)
        #expect(fits.segments.isEmpty)
    }

    @Test func paletteHex() {
        #expect(DiffPalette.light.background.hex == "#FFFFFF")
        #expect(DiffPalette.dark.selection.hex == "#388BFD4D")
        #expect(RGBA(0x2EA04326).over(RGBA(0x000000FF)).hex == "#07180A")
        // Text must stay readable on every line background (WCAG AA, 4.5:1).
        for p in [DiffPalette.light, DiffPalette.dark] {
            for bg in [p.background, p.additionBackground, p.deletionBackground, p.hunkHeaderBackground] {
                #expect(contrast(p.text, bg.over(p.background)) >= 4.5)
            }
        }
    }

    /// M2-18: the "Increase contrast" palettes keep text at 7:1 on every line background, word
    /// highlights included, line numbers at 7:1 on every gutter, and syntax colours at 7:1 on
    /// line backgrounds and 5:1 on word highlights (design plan §7 asks for at least 4.5:1).
    @Test func highContrastPalettes() {
        for kind in [PaletteAppearance.lightHighContrast, .darkHighContrast] {
            let p = DiffPalette.palette(kind)
            let lines = [p.background, p.additionBackground, p.deletionBackground, p.hunkHeaderBackground]
                .map { $0.over(p.background) }
            let words = [p.additionWord, p.deletionWord].map { $0.over(p.background) }
            let gutters = [p.gutterBackground, p.additionGutter, p.deletionGutter, p.fileHeaderBackground]
                .map { $0.over(p.background) }
            for bg in lines + words { #expect(contrast(p.text, bg) >= 7, "\(kind) text on \(bg.hex)") }
            for bg in gutters { #expect(contrast(p.secondaryText, bg) >= 7, "\(kind) line numbers on \(bg.hex)") }
            #expect(contrast(p.hunkHeaderText, p.hunkHeaderBackground.over(p.background)) >= 7)
            #expect(contrast(p.separator.over(p.background), p.background) >= 3, "\(kind) separator")
            let syntax = SyntaxPalette.palette(kind)
            for token in TokenKind.allCases {
                guard let c = syntax.color(for: token) else { continue }
                #expect(c.alpha == 1)
                for bg in lines { #expect(contrast(c, bg) >= 7, "\(kind) \(token) on \(bg.hex)") }
                for bg in words { #expect(contrast(c, bg) >= 5, "\(kind) \(token) on \(bg.hex)") }
            }
        }
    }

    @Test func paletteAppearanceFollowsTheSystem() {
        #expect(PaletteAppearance(name: .aqua) == .light)
        #expect(PaletteAppearance(name: .darkAqua) == .dark)
        #expect(PaletteAppearance(name: .accessibilityHighContrastAqua) == .lightHighContrast)
        #expect(PaletteAppearance(name: .accessibilityHighContrastDarkAqua) == .darkHighContrast)
        #expect(PaletteAppearance(name: .aqua, increaseContrast: true) == .lightHighContrast)
        #expect(PaletteAppearance(name: .darkAqua, increaseContrast: true) == .darkHighContrast)
        #expect(PaletteAppearance(name: nil) == .light)
        if let dark = NSAppearance(named: .darkAqua) {
            #expect(PaletteAppearance(dark) == .dark)
            #expect(DiffPalette.palette(for: dark).background.hex == "#111418")
            #expect(SyntaxPalette.palette(for: dark, increaseContrast: true).keyword.hex == "#FFB1AF")
        }
        #expect(PaletteAppearance.allCases.filter(\.isDark) == [.dark, .darkHighContrast])
    }

    func contrast(_ a: RGBA, _ b: RGBA) -> Double {
        func lum(_ c: RGBA) -> Double {
            func ch(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * ch(c.red) + 0.7152 * ch(c.green) + 0.0722 * ch(c.blue)
        }
        let (x, y) = (lum(a), lum(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    /// M2-17: code text and every syntax colour keep 4.5:1 on both find highlights, which are
    /// drawn over the plain background.
    @Test func findHighlightsKeepContrast() {
        for a in PaletteAppearance.allCases {
            let p = DiffPalette.palette(a), s = SyntaxPalette.palette(a), f = FindPalette.palette(a)
            let colours = [p.text] + TokenKind.allCases.compactMap { s.color(for: $0) }
            for fill in [f.match, f.current] {
                let bg = fill.over(p.background)
                for c in colours { #expect(contrast(c, bg) >= 4.5, "\(a) \(c.hex) on \(bg.hex)") }
            }
            #expect(f.outline.alpha == 1)
        }
    }

    @Test func diffFontFamily() {
        var m = DiffMetrics()
        #expect(m.font.fontName == NSFont.monospacedSystemFont(ofSize: 12, weight: .regular).fontName)
        m.fontFamily = "Menlo"
        #expect(m.font.familyName == "Menlo")
        m.fontFamily = "No Such Font Family"
        #expect(m.font.fontName == NSFont.monospacedSystemFont(ofSize: 12, weight: .regular).fontName)
    }

    @Test func syntaxPalette() {
        #expect(SyntaxPalette.light.color(for: .keyword)?.hex == "#A40E26")
        #expect(SyntaxPalette.dark.color(for: .string)?.hex == "#A5D6FF")
        #expect(SyntaxPalette.light.color(for: .plain) == nil)
        #expect(SyntaxPalette.dark.color(for: .punctuation) == nil)
        // Every coloured token has an opaque colour in both appearances.
        for token in TokenKind.allCases {
            if let c = SyntaxPalette.light.color(for: token) { #expect(c.alpha == 1) }
            #expect((SyntaxPalette.light.color(for: token) == nil) == (SyntaxPalette.dark.color(for: token) == nil))
        }
    }
}

/// M3-06: what VoiceOver reads for diff rows (line number, change type, text, comments).
@MainActor
struct DiffAccessibilityTests {
    static func line(_ kind: DiffLine.Kind, old: Int?, new: Int?) -> DiffLine {
        DiffLine(kind: kind, oldNumber: old, newNumber: new, textRange: 0..<0)
    }

    @Test func unifiedRowsSayNumberKindAndText() {
        #expect(DiffAccessibility.unified(Self.line(.addition, old: nil, new: 12), text: "let a = 1", comments: 0)
                == "Line 12, added: let a = 1")
        #expect(DiffAccessibility.unified(Self.line(.deletion, old: 11, new: nil), text: "let a = 0", comments: 2)
                == "Line 11, deleted: let a = 0, 2 comments")
        #expect(DiffAccessibility.unified(Self.line(.context, old: 9, new: 10), text: "   ", comments: 1)
                == "Line 10, unchanged: blank line, 1 comment")
    }

    @Test func splitRowsReadBothHalvesAndContextOnce() {
        let old = (Self.line(.deletion, old: 4, new: nil), "a")
        let new = (Self.line(.addition, old: nil, new: 4), "b")
        #expect(DiffAccessibility.split(old: old, new: new, comments: 0)
                == "Old line 4, deleted: a; New line 4, added: b")
        #expect(DiffAccessibility.split(old: nil, new: new, comments: 0) == "New line 4, added: b")
        let ctx = (Self.line(.context, old: 7, new: 8), "same")
        #expect(DiffAccessibility.split(old: ctx, new: ctx, comments: 0) == "Old line 7, unchanged: same")
    }

    @Test func longLinesAreCutAndHunksNamed() throws {
        let long = String(repeating: "x", count: 1_000)
        let label = DiffAccessibility.unified(Self.line(.addition, old: nil, new: 1), text: long, comments: 0)
        #expect(label.count < 400 && label.hasSuffix("…"))
        let patch = Array("diff --git a/a b/a\n--- a/a\n+++ b/a\n@@ -10,1 +12,1 @@ func load()\n-x\n+y\n".utf8)
        let h = try #require(try DiffStreamParser.parse(patch).files.first?.hunks.first)
        #expect(DiffAccessibility.hunk(h, section: " func load()") == "Changes at old line 10, new line 12: func load()")
        #expect(DiffAccessibility.hunk(h, section: "") == "Changes at old line 10, new line 12")
    }
}

/// M3-08: the tables generated from the String Catalog are in the bundle with both languages.
struct StringCatalogTests {
    @Test func bothLanguagesAreBuilt() {
        let names = stringsBundle().localizations
        #expect(names.contains { $0.caseInsensitiveCompare("zh-Hans") == .orderedSame })
        // A Mac set to Simplified Chinese gets the Chinese table, whatever case SwiftPM used.
        let chosen = Bundle.preferredLocalizations(from: names, forPreferences: ["zh-Hans-CN", "en"]).first
        #expect(chosen?.lowercased() == "zh-hans")
        #expect(localizedText("added", in: "zh-Hans") == "新增")
        #expect(localizedText("Old line %d", in: "zh-Hans").map { String(format: $0, 7) } == "旧版第 7 行")
    }
}

/// M3-07, visual spec "Hunk header": long function context ends in "…" and never wraps.
struct HunkHeaderFitTests {
    @Test func longHeadersAreCutWithAnEllipsis() {
        let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let text = LineText.plain("@@ -1,2 +1,2 @@ " + String(repeating: "func load() ", count: 40), font: font, color: .textColor)
        let cut = LineText.fitting(text.line, width: text.width, room: 300)
        let width = CGFloat(CTLineGetTypographicBounds(cut, nil, nil, nil))
        #expect(width <= 300 && width > 250)
        #expect(CTLineGetGlyphCount(cut) < CTLineGetGlyphCount(text.line))
        let short = LineText.plain("@@ -1 +1 @@", font: font, color: .textColor)
        #expect(LineText.fitting(short.line, width: short.width, room: 300) === short.line)
    }
}

/// M3-07: the type and gutter sizes in Design/visual-spec.md.
struct VisualSpecMetricsTests {
    @Test func typeAndGutterMatchTheSpec() {
        let m = DiffMetrics()
        #expect(m.fontSize == 12 && m.rowHeight == 17 && m.tabWidth == 4 && m.gutterPadding == 8)
        let g = LineGeometry(metrics: m, digits: 1)
        #expect(abs(g.numberWidth - (3 * g.charWidth + 16)) < 0.001, "numbers get at least 3 digits and 8 pt padding")
        #expect(LineGeometry(metrics: m, digits: 5).numberWidth > g.numberWidth)
        #expect(g.signWidth > 0, "the + and − column is always there")
        let light = DiffPalette.palette(PaletteAppearance(name: .aqua))
        #expect(light.hunkHeaderText == light.secondaryText)
    }
}
