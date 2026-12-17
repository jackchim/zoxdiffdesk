import Foundation


/// How a file's bytes were turned into text (design plan §6.2, item 3).
public struct DetectedEncoding: Hashable, Sendable {
    public enum Source: String, Sendable { case manual, attribute, bom, utf8, candidate, fallback }
    public var encoding: String.Encoding
    public var source: Source
    /// Bytes to skip at the start of the file (a BOM).
    public var bomLength: Int = 0
    /// True when nothing matched and the text is shown byte by byte as Latin-1 ("encoding unknown").
    public var isUnknown: Bool { source == .fallback }

    public init(encoding: String.Encoding, source: Source, bomLength: Int = 0) {
        self.encoding = encoding; self.source = source; self.bomLength = bomLength
    }
}

/// Detection order: the user's choice for this file → `working-tree-encoding` attribute → BOM →
/// strict UTF-8 → candidate list (default from the system language) → Latin-1 marked as unknown.
///
/// About the attribute: git stores such files as UTF-8 and re-encodes only the working tree, so
/// blobs and `git diff` output are UTF-8. The attribute therefore means "this file is UTF-8 in
/// the diff"; its own encoding is used only for bytes that are not valid UTF-8 (a blob committed
/// before the attribute was added).
///
/// All diff logic and comment anchors work on raw bytes; this only decides how they are displayed.
public struct TextDecoding: Sendable {
    public var candidates: [String.Encoding]

    public init(candidates: [String.Encoding]) { self.candidates = candidates }

    /// Candidate list for a BCP-47 language such as "zh-Hans", "zh-Hant-TW", "ja-JP".
    public init(preferredLanguage: String) {
        self.candidates = Self.defaultCandidates(for: preferredLanguage)
    }

    public static func defaultCandidates(for language: String) -> [String.Encoding] {
        let l = language.lowercased()
        if l.hasPrefix("zh") {
            let traditional = l.contains("hant") || l.hasSuffix("-tw") || l.hasSuffix("-hk") || l.hasSuffix("-mo")
            let e: String.Encoding? = traditional ? String.Encoding.big5 : String.Encoding.gb18030
            return e.map { [$0] } ?? []
        }
        if l.hasPrefix("ja") { return [.shiftJIS] }
        return []
    }

    public func detect(_ bytes: some Collection<UInt8>, attribute: String? = nil,
                       override: String.Encoding? = nil) -> DetectedEncoding {
        if let override { return DetectedEncoding(encoding: override, source: .manual) }
        if let a = attribute {
            // git keeps such files as UTF-8, so valid UTF-8 needs no lookup of the attribute's
            // own encoding (which some platforms, e.g. Linux Foundation for GB18030, lack).
            if Self.isValidUTF8(bytes) { return DetectedEncoding(encoding: .utf8, source: .attribute) }
            if let enc = Self.encoding(ianaName: a) { return DetectedEncoding(encoding: enc, source: .attribute) }
        }
        let head = Array(bytes.prefix(3))
        if head.starts(with: [0xEF, 0xBB, 0xBF]) { return DetectedEncoding(encoding: .utf8, source: .bom, bomLength: 3) }
        if head.starts(with: [0xFF, 0xFE]) { return DetectedEncoding(encoding: .utf16LittleEndian, source: .bom, bomLength: 2) }
        if head.starts(with: [0xFE, 0xFF]) { return DetectedEncoding(encoding: .utf16BigEndian, source: .bom, bomLength: 2) }
        if Self.isValidUTF8(bytes) { return DetectedEncoding(encoding: .utf8, source: .utf8) }
        let data = Data(bytes)
        for c in candidates where String(data: data, encoding: c) != nil {
            return DetectedEncoding(encoding: c, source: .candidate)
        }
        return DetectedEncoding(encoding: .isoLatin1, source: .fallback)
    }

    /// Decodes one line (or a whole file) with a detected encoding. Never fails: undecodable
    /// input falls back to Latin-1, which maps every byte to one character.
    public static func decode(_ bytes: some Collection<UInt8>, as e: DetectedEncoding) -> String {
        let body = Data(bytes.dropFirst(e.bomLength))
        if let s = String(data: body, encoding: e.encoding) { return s }
        return String(data: body, encoding: .isoLatin1) ?? String(decoding: body, as: UTF8.self)
    }

    public static func isValidUTF8(_ bytes: some Collection<UInt8>) -> Bool {
        var it = bytes.makeIterator()
        var decoder = UTF8()
        while true {
            switch decoder.decode(&it) {
            case .scalarValue: continue
            case .emptyInput: return true
            case .error: return false
            }
        }
    }

    /// Maps the value of the `working-tree-encoding` attribute to a Foundation encoding.
    public static func encoding(ianaName: String) -> String.Encoding? {
        switch ianaName.uppercased() {
        case "UTF-8", "UTF8": return .utf8
        case "UTF-16LE": return .utf16LittleEndian
        case "UTF-16BE": return .utf16BigEndian
        case "UTF-16": return .utf16
        case "ISO-8859-1", "LATIN1": return .isoLatin1
        case "SHIFT_JIS", "SHIFT-JIS", "SJIS": return .shiftJIS
        case "GB18030": return .gb18030
        case "BIG5": return .big5
        case "EUC-JP": return .japaneseEUC
        case "WINDOWS-1252", "CP1252": return .windowsCP1252
        default: break
        }
        #if canImport(Darwin)
        let cf = CFStringConvertIANACharSetNameToEncoding(ianaName as CFString)
        guard cf != kCFStringEncodingInvalidId else { return nil }
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
        #else
        return nil
        #endif
    }
}

/// An encoding the user can pick for one file from the file header menu (M1-27).
public struct EncodingChoice: Hashable, Sendable, Identifiable {
    /// IANA name, also the value stored for the file.
    public let id: String
    public let displayName: String
    public let encoding: String.Encoding
}

extension TextDecoding {
    /// The encodings offered in the file header menu, in menu order. Encodings this platform
    /// cannot decode are left out.
    public static var choices: [EncodingChoice] {
        let all: [(String, String, String.Encoding?)] = [
            ("UTF-8", "Unicode (UTF-8)", .utf8),
            ("UTF-16LE", "Unicode (UTF-16 LE)", .utf16LittleEndian),
            ("UTF-16BE", "Unicode (UTF-16 BE)", .utf16BigEndian),
            ("GB18030", "Chinese Simplified (GB 18030)", .gb18030),
            ("Big5", "Chinese Traditional (Big 5)", .big5),
            ("Shift_JIS", "Japanese (Shift JIS)", .shiftJIS),
            ("EUC-JP", "Japanese (EUC)", .japaneseEUC),
            ("EUC-KR", "Korean (EUC)", encoding(ianaName: "EUC-KR")),
            ("windows-1252", "Western (Windows Latin 1)", .windowsCP1252),
            ("ISO-8859-1", "Western (ISO Latin 1)", .isoLatin1),
        ]
        return all.compactMap { id, name, e in e.map { EncodingChoice(id: id, displayName: name, encoding: $0) } }
    }

    /// The choice stored for a file, by IANA name.
    public static func choice(id: String) -> EncodingChoice? {
        choices.first { $0.id.caseInsensitiveCompare(id) == .orderedSame }
    }
}

extension String.Encoding {
    /// GB 18030 (simplified Chinese). Available through CoreFoundation on Apple platforms.
    public static var gb18030: String.Encoding? {
        #if canImport(Darwin)
        let cf = CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
        #else
        return nil
        #endif
    }

    /// Big5 (traditional Chinese).
    public static var big5: String.Encoding? {
        #if canImport(Darwin)
        let cf = CFStringEncoding(CFStringEncodings.big5.rawValue)
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
        #else
        return nil
        #endif
    }
}
