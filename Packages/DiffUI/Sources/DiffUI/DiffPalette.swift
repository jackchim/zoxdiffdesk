import AppKit
import DiffCore

/// An sRGB colour stored as 0xRRGGBBAA so the visual spec and the code share one source.
public struct RGBA: Hashable, Sendable {
    public let value: UInt32
    public init(_ value: UInt32) { self.value = value }
    public var red: Double { Double((value >> 24) & 0xFF) / 255 }
    public var green: Double { Double((value >> 16) & 0xFF) / 255 }
    public var blue: Double { Double((value >> 8) & 0xFF) / 255 }
    public var alpha: Double { Double(value & 0xFF) / 255 }
    public var nsColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
    /// This colour drawn over an opaque `base`.
    public func over(_ base: RGBA) -> RGBA {
        let a = alpha
        func ch(_ f: Double, _ b: Double) -> UInt32 { UInt32((f * a + b * (1 - a)) * 255 + 0.5) }
        return RGBA(ch(red, base.red) << 24 | ch(green, base.green) << 16 | ch(blue, base.blue) << 8 | 0xFF)
    }
    /// Hex string for documentation, e.g. `#E6FFEC`.
    public var hex: String {
        let rgb = String(value >> 8, radix: 16, uppercase: true)
        let a = value & 0xFF
        let pad = String(repeating: "0", count: 6 - rgb.count) + rgb
        return a == 0xFF ? "#\(pad)" : "#\(pad)" + String(format: "%02X", a)
    }
}

/// Colours for one appearance. Values are the M0-08 draft (Design/visual-spec.md). Colours with
/// alpha are drawn over `background`.
public struct DiffPalette: Sendable {
    public var background: RGBA
    public var text: RGBA
    public var secondaryText: RGBA
    public var gutterBackground: RGBA
    public var additionBackground: RGBA
    public var additionGutter: RGBA
    public var additionWord: RGBA
    public var deletionBackground: RGBA
    public var deletionGutter: RGBA
    public var deletionWord: RGBA
    public var hunkHeaderBackground: RGBA
    public var hunkHeaderText: RGBA
    public var fileHeaderBackground: RGBA
    public var separator: RGBA
    public var selection: RGBA

    /// Light values: design plan v1.3 §7 "diff 行的视觉规范"; gutters one step darker.
    public static let light = DiffPalette(
        background: RGBA(0xFFFFFFFF), text: RGBA(0x1F2328FF), secondaryText: RGBA(0x656D76FF),
        gutterBackground: RGBA(0xF6F8FAFF),
        additionBackground: RGBA(0xE6FFECFF), additionGutter: RGBA(0xCCF7D6FF), additionWord: RGBA(0xABF2BCFF),
        deletionBackground: RGBA(0xFFEBE9FF), deletionGutter: RGBA(0xFFD6D3FF), deletionWord: RGBA(0xFFC1C0FF),
        hunkHeaderBackground: RGBA(0xDDF4FFFF), hunkHeaderText: RGBA(0x656D76FF),
        fileHeaderBackground: RGBA(0xF6F8FAFF), separator: RGBA(0xD0D7DEFF), selection: RGBA(0x0969DA33))

    /// Dark values: the plan's tints (green #2EA043, red #F85149, blue #388BFD at 15% / 40%)
    /// over a neutral dark background; gutters at 25%.
    public static let dark = DiffPalette(
        background: RGBA(0x111418FF), text: RGBA(0xE3E8EEFF), secondaryText: RGBA(0x8C96A1FF),
        gutterBackground: RGBA(0x161A1FFF),
        additionBackground: RGBA(0x2EA04326), additionGutter: RGBA(0x2EA04340), additionWord: RGBA(0x2EA04366),
        deletionBackground: RGBA(0xF8514926), deletionGutter: RGBA(0xF8514940), deletionWord: RGBA(0xF8514966),
        hunkHeaderBackground: RGBA(0x388BFD26), hunkHeaderText: RGBA(0x8C96A1FF),
        fileHeaderBackground: RGBA(0x161A1FFF), separator: RGBA(0x30363DFF), selection: RGBA(0x388BFD4D))

    /// Picks the palette for an appearance.
    public static func palette(for appearance: NSAppearance) -> DiffPalette {
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
    }
}

/// Syntax colours approved at the M1-19 design review (2026-12-17). GitHub's code colours,
/// adjusted so every token keeps 4.5:1 on every line background, word highlights included
/// (`Tools/design/make-mockups.py` checks this and fails below 4.5:1).
public struct SyntaxPalette: Sendable {
    public var keyword: RGBA
    public var string: RGBA
    public var comment: RGBA
    public var number: RGBA
    public var constant: RGBA
    public var type: RGBA
    public var function: RGBA
    public var property: RGBA
    public var tag: RGBA
    public var attribute: RGBA
    public var escape: RGBA
    public var label: RGBA

    public static let light = SyntaxPalette(
        keyword: RGBA(0xA40E26FF), string: RGBA(0x0A3069FF), comment: RGBA(0x4D555EFF), number: RGBA(0x0550AEFF),
        constant: RGBA(0x0550AEFF), type: RGBA(0x953800FF), function: RGBA(0x6639BAFF), property: RGBA(0x0550AEFF),
        tag: RGBA(0x116329FF), attribute: RGBA(0x0550AEFF), escape: RGBA(0x116329FF), label: RGBA(0x953800FF))

    public static let dark = SyntaxPalette(
        keyword: RGBA(0xFF9492FF), string: RGBA(0xA5D6FFFF), comment: RGBA(0xB1BAC4FF), number: RGBA(0x79C0FFFF),
        constant: RGBA(0x79C0FFFF), type: RGBA(0xFFA657FF), function: RGBA(0xD2A8FFFF), property: RGBA(0x79C0FFFF),
        tag: RGBA(0x7EE787FF), attribute: RGBA(0x79C0FFFF), escape: RGBA(0x7EE787FF), label: RGBA(0xFFA657FF))

    /// Colour for a token; nil means the line's normal text colour.
    public func color(for token: TokenKind) -> RGBA? {
        switch token {
        case .keyword: keyword
        case .string: string
        case .comment: comment
        case .number: number
        case .constant: constant
        case .type: type
        case .function: function
        case .property: property
        case .tag: tag
        case .attribute: attribute
        case .escape: escape
        case .label: label
        case .plain, .variable, .operator, .punctuation: nil
        }
    }

    /// Picks the palette for an appearance.
    public static func palette(for appearance: NSAppearance) -> SyntaxPalette {
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
    }
}

/// Metrics shared by the table and the row views.
public struct DiffMetrics: Sendable {
    public var fontSize: CGFloat = 12
    public var lineHeightMultiple: CGFloat = 1.45
    public var gutterPadding: CGFloat = 8
    public var tabWidth = 4
    public init() {}
    public var font: NSFont { NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular) }
    public var rowHeight: CGFloat { (fontSize * lineHeightMultiple).rounded() }
}
