import Foundation

/// Removes personal details from text before it is logged or put in a diagnostic report
/// (design plan §10b): the home folder becomes `~`, and anything shaped like an email address
/// becomes `<email>`.
public struct Redactor: Sendable {
    /// The user's home folder, without a trailing slash.
    public let home: String
    /// Mixed into path hashes so they can't be looked up in a table of common paths.
    public let salt: String

    /// A redactor for `home`; `salt` should be random and kept per Mac.
    public init(home: String, salt: String) {
        var h = home
        while h.count > 1, h.hasSuffix("/") { h.removeLast() }
        self.home = h; self.salt = salt
    }

    /// `text` with the home folder shortened and email addresses removed.
    public func redact(_ text: String) -> String {
        var out = text
        if home.count > 1 { out = Self.replaceHome(home, in: out) }
        return Self.removeEmails(out)
    }

    /// Replaces `home` where it is a whole path prefix: `/Users/ann/x` and `/Users/ann`, not `/Users/anna`.
    static func replaceHome(_ home: String, in text: String) -> String {
        var out = ""
        var rest = text[...]
        while let r = rest.range(of: home) {
            let next = rest[r.upperBound...].first
            let whole = next.map { !($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" || $0 == ".") } ?? true
            out += rest[..<r.lowerBound]
            out += whole ? "~" : String(rest[r])
            rest = rest[r.upperBound...]
        }
        return out + rest
    }

    /// A 16-hex-digit token for `path`: the same on this Mac, and not reversible.
    public func hashPath(_ path: String) -> String {
        var h: UInt64 = 0xcbf29ce484222325           // FNV-1a, 64 bit
        for b in (salt + "\u{0}" + path).utf8 {
            h ^= UInt64(b)
            h = h &* 0x100000001b3
        }
        return "path#" + String(h, radix: 16).leftPadded(to: 16)
    }

    /// Replaces every `local@domain.tld` with `<email>`.
    static func removeEmails(_ text: String) -> String {
        let bytes = Array(text.utf8)
        guard bytes.contains(UInt8(ascii: "@")) else { return text }
        func isLocal(_ b: UInt8) -> Bool {
            isAlnum(b) || b == UInt8(ascii: ".") || b == UInt8(ascii: "_") || b == UInt8(ascii: "%")
                || b == UInt8(ascii: "+") || b == UInt8(ascii: "-")
        }
        func isDomain(_ b: UInt8) -> Bool { isAlnum(b) || b == UInt8(ascii: ".") || b == UInt8(ascii: "-") }
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        var i = 0
        while i < bytes.count {
            guard bytes[i] == UInt8(ascii: "@") else { out.append(bytes[i]); i += 1; continue }
            // Local part: walk back over what was already copied.
            var localStart = out.count
            while localStart > 0, isLocal(out[localStart - 1]) { localStart -= 1 }
            var end = i + 1
            while end < bytes.count, isDomain(bytes[end]) { end += 1 }
            var domain = Array(bytes[(i + 1)..<end])
            while let last = domain.last, last == UInt8(ascii: ".") || last == UInt8(ascii: "-") { domain.removeLast() }
            let dot = domain.lastIndex(of: UInt8(ascii: "."))
            let tldOK = dot.map { domain.count - $0 - 1 >= 2 } ?? false
            if localStart < out.count, tldOK {
                out.removeSubrange(localStart...)
                out.append(contentsOf: Array("<email>".utf8))
                i += 1 + domain.count
            } else {
                out.append(bytes[i]); i += 1
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    private static func isAlnum(_ b: UInt8) -> Bool {
        (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A)
    }
}

extension String {
    fileprivate func leftPadded(to n: Int) -> String {
        count >= n ? self : String(repeating: "0", count: n - count) + self
    }
}
