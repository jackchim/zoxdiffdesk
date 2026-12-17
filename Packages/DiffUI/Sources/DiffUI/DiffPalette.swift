import AppKit

/// An sRGB colour stored as 0xRRGGBBAA so the visual spec and the code share one source.
public struct RGBA: Hashable, Sendable {
    public let value: UInt32
    public init(_ value: UInt32) { self.value = value }
    public var red: Double { Double((value >> 24) & 0xFF) / 255 }
    public var green: Double { Double((value >> 16) & 0xFF) / 255 }
    public var blue: Double { Double((value >> 8) & 0xFF) / 255 }
    public var alpha: Double { Double(value & 0xFF) / 255 }
    public var nsColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
    /// Hex string for documentation, e.g. `#E6F6EA`.
    public var hex: String {
        let rgb = String(value >> 8, radix: 16, uppercase: true)
        let a = value & 0xFF
        let pad = String(repeating: "0", count: 6 - rgb.count) + rgb
        return a == 0xFF ? "#\(pad)" : "#\(pad)" + String(format: "%02X", a)
    }
}

/// Colours for one appearance. Values are the M0-08 draft (Design/visual-spec.md).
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

    public static let light = DiffPalette(
        background: RGBA(0xFFFFFFFF), text: RGBA(0x1D2228FF), secondaryText: RGBA(0x5E6772FF),
        gutterBackground: RGBA(0xF7F8FAFF),
        additionBackground: RGBA(0xE8F7ECFF), additionGutter: RGBA(0xD0F0D9FF), additionWord: RGBA(0xACE6BDFF),
        deletionBackground: RGBA(0xFDEDEBFF), deletionGutter: RGBA(0xFAD9D6FF), deletionWord: RGBA(0xF5B4AEFF),
        hunkHeaderBackground: RGBA(0xE9F3FDFF), hunkHeaderText: RGBA(0x4A5866FF),
        fileHeaderBackground: RGBA(0xF3F5F8FF), separator: RGBA(0xD9DEE4FF), selection: RGBA(0x0A64D433))

    public static let dark = DiffPalette(
        background: RGBA(0x111418FF), text: RGBA(0xE3E8EEFF), secondaryText: RGBA(0x8C96A1FF),
        gutterBackground: RGBA(0x161A1FFF),
        additionBackground: RGBA(0x15291DFF), additionGutter: RGBA(0x1C3826FF), additionWord: RGBA(0x24603AFF),
        deletionBackground: RGBA(0x2D1719FF), deletionGutter: RGBA(0x40201FFF), deletionWord: RGBA(0x7A2F2BFF),
        hunkHeaderBackground: RGBA(0x15202EFF), hunkHeaderText: RGBA(0x93A3B5FF),
        fileHeaderBackground: RGBA(0x1A1F25FF), separator: RGBA(0x2B323AFF), selection: RGBA(0x3A8DFF44))

    /// Picks the palette for an appearance.
    public static func palette(for appearance: NSAppearance) -> DiffPalette {
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
    }
}

/// Metrics shared by the table and the row views.
public struct DiffMetrics: Sendable {
    public var fontSize: CGFloat = 12
    public var lineHeightMultiple: CGFloat = 1.5
    public var gutterPadding: CGFloat = 8
    public var tabWidth = 4
    public init() {}
    public var font: NSFont { NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular) }
    public var rowHeight: CGFloat { (fontSize * lineHeightMultiple).rounded() }
}
