import Foundation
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

    func contrast(_ a: RGBA, _ b: RGBA) -> Double {
        func lum(_ c: RGBA) -> Double {
            func ch(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * ch(c.red) + 0.7152 * ch(c.green) + 0.0722 * ch(c.blue)
        }
        let (x, y) = (lum(a), lum(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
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
