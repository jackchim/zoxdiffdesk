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

    /// Light "Increase contrast" values (M2-18): GitHub's light high-contrast diff colours,
    /// near-black text and a darker separator. Text keeps 7:1 on every line background, word
    /// highlights included, and line numbers keep 7:1 on every gutter.
    public static let lightHighContrast = DiffPalette(
        background: RGBA(0xFFFFFFFF), text: RGBA(0x0E1116FF), secondaryText: RGBA(0x40464DFF),
        gutterBackground: RGBA(0xF0F3F6FF),
        additionBackground: RGBA(0xD2FEDBFF), additionGutter: RGBA(0xB4F5C4FF), additionWord: RGBA(0x82E596FF),
        deletionBackground: RGBA(0xFFE6E3FF), deletionGutter: RGBA(0xFFD7D2FF), deletionWord: RGBA(0xFFBAB4FF),
        hunkHeaderBackground: RGBA(0xD1EEFFFF), hunkHeaderText: RGBA(0x40464DFF),
        fileHeaderBackground: RGBA(0xF0F3F6FF), separator: RGBA(0x88929DFF), selection: RGBA(0x0349B44D))

    /// Dark "Increase contrast" values (M2-18): a darker background, brighter text and tints
    /// (green #09B43A, red #FF6A69, blue #409EFF at the same 15% / 25% / 40%), and a separator
    /// that stands out at 5:1.
    public static let darkHighContrast = DiffPalette(
        background: RGBA(0x0A0C10FF), text: RGBA(0xF0F3F6FF), secondaryText: RGBA(0xBDC4CCFF),
        gutterBackground: RGBA(0x12161CFF),
        additionBackground: RGBA(0x09B43A26), additionGutter: RGBA(0x09B43A40), additionWord: RGBA(0x09B43A66),
        deletionBackground: RGBA(0xFF6A6926), deletionGutter: RGBA(0xFF6A6940), deletionWord: RGBA(0xFF6A6966),
        hunkHeaderBackground: RGBA(0x409EFF26), hunkHeaderText: RGBA(0xBDC4CCFF),
        fileHeaderBackground: RGBA(0x12161CFF), separator: RGBA(0x7A828EFF), selection: RGBA(0x409EFF4D))

    /// The palette for one of the four appearances.
    public static func palette(_ appearance: PaletteAppearance) -> DiffPalette {
        switch appearance {
        case .light: .light
        case .dark: .dark
        case .lightHighContrast: .lightHighContrast
        case .darkHighContrast: .darkHighContrast
        }
    }

    /// Picks the palette for an appearance.
    public static func palette(for appearance: NSAppearance, increaseContrast: Bool = false) -> DiffPalette {
        palette(PaletteAppearance(appearance, increaseContrast: increaseContrast))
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

    /// Light "Increase contrast" values (M2-18): GitHub's light high-contrast code colours,
    /// darkened where needed so every token keeps 7:1 on every line background and 5:1 on word
    /// highlights.
    public static let lightHighContrast = SyntaxPalette(
        keyword: RGBA(0x9A101EFF), string: RGBA(0x032563FF), comment: RGBA(0x464D56FF), number: RGBA(0x023B95FF),
        constant: RGBA(0x023B95FF), type: RGBA(0x702C00FF), function: RGBA(0x5E2AB4FF), property: RGBA(0x023B95FF),
        tag: RGBA(0x024C1AFF), attribute: RGBA(0x023B95FF), escape: RGBA(0x024C1AFF), label: RGBA(0x702C00FF))

    /// Dark "Increase contrast" values (M2-18), with the same limits as the light ones.
    public static let darkHighContrast = SyntaxPalette(
        keyword: RGBA(0xFFB1AFFF), string: RGBA(0xADDCFFFF), comment: RGBA(0xC5CCD4FF), number: RGBA(0x91CBFFFF),
        constant: RGBA(0x91CBFFFF), type: RGBA(0xFFB757FF), function: RGBA(0xDBB7FFFF), property: RGBA(0x91CBFFFF),
        tag: RGBA(0x72F088FF), attribute: RGBA(0x91CBFFFF), escape: RGBA(0x72F088FF), label: RGBA(0xFFB757FF))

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

    /// The palette for one of the four appearances.
    public static func palette(_ appearance: PaletteAppearance) -> SyntaxPalette {
        switch appearance {
        case .light: .light
        case .dark: .dark
        case .lightHighContrast: .lightHighContrast
        case .darkHighContrast: .darkHighContrast
        }
    }

    /// Picks the palette for an appearance.
    public static func palette(for appearance: NSAppearance, increaseContrast: Bool = false) -> SyntaxPalette {
        palette(PaletteAppearance(appearance, increaseContrast: increaseContrast))
    }
}

/// Which of the four palettes to draw with (design plan §7): light or dark, each with an
/// "Increase contrast" variant.
public enum PaletteAppearance: String, CaseIterable, Hashable, Sendable {
    case light, dark, lightHighContrast, darkHighContrast

    /// The appearance names this type tells apart, in the order `bestMatch(from:)` is asked.
    static var names: [NSAppearance.Name] {
        [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]
    }

    /// Maps an appearance name. `increaseContrast` is the system's "Increase contrast"
    /// setting, used when the name itself is not a high-contrast one.
    public init(name: NSAppearance.Name?, increaseContrast: Bool = false) {
        if name == .accessibilityHighContrastAqua {
            self = .lightHighContrast
        } else if name == .accessibilityHighContrastDarkAqua {
            self = .darkHighContrast
        } else if name == .darkAqua {
            self = increaseContrast ? .darkHighContrast : .dark
        } else {
            self = increaseContrast ? .lightHighContrast : .light
        }
    }

    /// The palette for a view's effective appearance.
    public init(_ appearance: NSAppearance, increaseContrast: Bool = false) {
        self.init(name: appearance.bestMatch(from: Self.names), increaseContrast: increaseContrast)
    }

    /// Whether this is one of the dark palettes.
    public var isDark: Bool { self == .dark || self == .darkHighContrast }
}

/// Find-in-diff highlights (M2-13), approved at the M2-17 design review (2026-12-17). Each is
/// drawn over the plain background, in place of the line's tint, so code text and every syntax
/// colour keep 4.5:1 on it (`Tools/design/make-mockups.py`, `find_contrast()`).
public struct FindPalette: Sendable {
    /// Every match.
    public var match: RGBA
    /// The current match.
    public var current: RGBA
    /// The outline around the current match.
    public var outline: RGBA

    public static let light = FindPalette(match: RGBA(0xFFF1A8FF), current: RGBA(0xFFD33DFF), outline: RGBA(0xBF8700FF))

    /// rgba(187, 128, 9) at 25% and 42% over the background.
    public static let dark = FindPalette(match: RGBA(0xBB800940), current: RGBA(0xBB80096B), outline: RGBA(0xE3B341FF))

    /// The highlights for one of the four appearances; "Increase contrast" keeps the same ones,
    /// which stay above 5:1 on its backgrounds.
    public static func palette(_ appearance: PaletteAppearance) -> FindPalette {
        appearance.isDark ? .dark : .light
    }
}

/// Metrics shared by the table and the row views.
public struct DiffMetrics: Sendable {
    public var fontSize: CGFloat = 12
    public var lineHeightMultiple: CGFloat = 1.45
    public var gutterPadding: CGFloat = 8
    public var tabWidth = 4
    /// Settings > Appearance > Font: a monospaced font family, or empty for SF Mono.
    public var fontFamily = ""
    /// Settings > Appearance > Word wrap: long lines continue on more rows instead of
    /// scrolling sideways (design plan §7, §8: row heights then vary).
    public var wrapLines = false
    public init() {}
    /// The diff font: `fontFamily` when it is installed, SF Mono otherwise.
    public var font: NSFont {
        if !fontFamily.isEmpty,
           let f = NSFont(descriptor: NSFontDescriptor(fontAttributes: [.family: fontFamily]), size: fontSize),
           f.familyName == fontFamily {
            return f
        }
        return NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
    }
    public var rowHeight: CGFloat { (fontSize * lineHeightMultiple).rounded() }
}
