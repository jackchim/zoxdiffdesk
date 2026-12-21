import Foundation

/// A review command that has a single-key shortcut (design plan §7.8, 1.1-05 / US-14).
public enum ReviewCommand: String, CaseIterable, Sendable {
    case nextCommit, previousCommit, nextFile, previousFile, nextHunk, previousHunk
    case toggleViewed, toggleFold, approve, requestChanges

    /// The command's name, as in the menus.
    public var title: String {
        switch self {
        case .nextCommit: L("Next Commit")
        case .previousCommit: L("Previous Commit")
        case .nextFile: L("Next File")
        case .previousFile: L("Previous File")
        case .nextHunk: L("Next Hunk")
        case .previousHunk: L("Previous Hunk")
        case .toggleViewed: L("Toggle Viewed")
        case .toggleFold: L("Fold or Unfold File")
        case .approve: L("Approve")
        case .requestChanges: L("Request Changes")
        }
    }
}

/// One key, alone or with ⌥. Command and Control are left to the menus, and Shift is never part
/// of a binding: a key that needs Shift on some layouts (`[`, `]`) still works with it held.
public struct KeyBinding: Hashable, Codable, Sendable {
    /// The key's character, lowercased; `" "` is Space.
    public var key: String
    /// True when ⌥ is held.
    public var option: Bool

    /// Makes a binding; nil when `key` is not one character that a binding may use.
    public init?(key: String, option: Bool = false) {
        let k = key.lowercased()
        guard k.count == 1, let c = k.unicodeScalars.first, k.unicodeScalars.count == 1,
              Self.allowed(c) else { return nil }
        self.key = k; self.option = option
    }

    /// A binding written in this file and known to be valid.
    fileprivate init(checked key: String, option: Bool) { self.key = key; self.option = option }

    /// Letters, digits, Space and the punctuation keys of a US keyboard. Return, Tab, Escape,
    /// the arrows and Delete keep their usual jobs.
    static func allowed(_ c: Unicode.Scalar) -> Bool {
        if c == " " { return true }
        if ("a"..."z").contains(c) || ("0"..."9").contains(c) { return true }
        return "[]\\;',./-=`".unicodeScalars.contains(c)
    }

    /// True for a key that is typed without Shift on every layout this build knows (letters,
    /// digits, Space); for the others Shift may be down when the key is pressed.
    var needsNoShift: Bool {
        guard let c = key.unicodeScalars.first else { return true }
        return c == " " || ("a"..."z").contains(c) || ("0"..."9").contains(c)
    }

    /// As shown in menus and Settings: `J`, `⌥A`, `Space`, `]`.
    public var display: String {
        (option ? "⌥" : "") + (key == " " ? L("Space") : key.uppercased())
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let key = try c.decode(String.self, forKey: .key)
        let option = try c.decodeIfPresent(Bool.self, forKey: .option) ?? false
        guard let b = KeyBinding(key: key, option: option) else {
            throw DecodingError.dataCorruptedError(forKey: .key, in: c, debugDescription: "not a single allowed key")
        }
        self = b
    }

    private enum CodingKeys: String, CodingKey { case key, option }
}

/// The single-key shortcuts in use: the defaults of §7.8 with the user's changes on top.
/// No two commands share a key.
public struct KeyBindings: Hashable, Sendable {
    /// The `UserDefaults` key; the value is JSON of the changed bindings only.
    public static let defaultsKey = "reviewKeyBindings"

    /// The bindings of design plan §7.8.
    public static let defaults: [ReviewCommand: KeyBinding] = {
        func k(_ s: String, _ option: Bool = false) -> KeyBinding {
            KeyBinding(checked: s, option: option)
        }
        return [
            .nextCommit: k("j"), .previousCommit: k("k"), .nextFile: k("]"), .previousFile: k("["),
            .nextHunk: k("n"), .previousHunk: k("p"), .toggleViewed: k("v"), .toggleFold: k(" "),
            .approve: k("a", true), .requestChanges: k("r", true),
        ]
    }()

    private var changed: [ReviewCommand: KeyBinding] = [:]

    /// The defaults.
    public init() {}

    /// The key of `command`.
    public func binding(_ command: ReviewCommand) -> KeyBinding? {
        changed[command] ?? Self.defaults[command]
    }

    /// True when `command` has its default key.
    public func isDefault(_ command: ReviewCommand) -> Bool { changed[command] == nil }

    /// The command a key press runs, if any.
    public func command(for key: String, option: Bool, shift: Bool = false) -> ReviewCommand? {
        guard let b = KeyBinding(key: key, option: option) else { return nil }
        if shift && b.needsNoShift { return nil }
        return ReviewCommand.allCases.first { binding($0) == b }
    }

    /// Gives `command` a new key. When another command already has it, nothing changes and
    /// that command comes back; nil means the key was set.
    @discardableResult
    public mutating func set(_ b: KeyBinding, for command: ReviewCommand) -> ReviewCommand? {
        if let other = ReviewCommand.allCases.first(where: { $0 != command && binding($0) == b }) { return other }
        changed[command] = b == Self.defaults[command] ? nil : b
        return nil
    }

    /// Puts `command` back on its default key; like `set`, it returns the command that has
    /// taken that key, if one has.
    @discardableResult
    public mutating func reset(_ command: ReviewCommand) -> ReviewCommand? {
        guard let d = Self.defaults[command] else { return nil }
        return set(d, for: command)
    }

    /// Every command back on its default key.
    public mutating func resetAll() { changed = [:] }

    /// The stored bindings. Anything unreadable, or a set in which two commands share a key, is
    /// ignored and the defaults are used.
    public static func load(_ d: UserDefaults) -> KeyBindings {
        guard let data = d.data(forKey: defaultsKey),
              let stored = try? JSONDecoder().decode([String: KeyBinding].self, from: data) else { return KeyBindings() }
        var out = KeyBindings()
        for (name, b) in stored {
            guard let c = ReviewCommand(rawValue: name) else { continue }
            out.changed[c] = b == defaults[c] ? nil : b
        }
        let used = ReviewCommand.allCases.compactMap { out.binding($0) }
        return Set(used).count == used.count ? out : KeyBindings()
    }

    /// Stores the changed bindings, or removes the key when nothing is changed.
    public func save(_ d: UserDefaults) {
        guard !changed.isEmpty else { d.removeObject(forKey: Self.defaultsKey); return }
        let byName = Dictionary(uniqueKeysWithValues: changed.map { ($0.key.rawValue, $0.value) })
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        if let data = try? encoder.encode(byName) { d.set(data, forKey: Self.defaultsKey) }
    }
}
