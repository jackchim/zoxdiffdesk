/// Maps file paths to the grammar that should highlight them.
///
/// M0 only decides *which* language a file is; tokenising arrives in M1 once the
/// SwiftTreeSitter dependency (decision D4) is approved at the M0-09 gate.
public struct Language: Hashable, Sendable {
    /// Stable identifier, e.g. `"swift"`.
    public let id: String
    /// Name shown in the UI.
    public let displayName: String

    public init(id: String, displayName: String) {
        self.id = id
        self.displayName = displayName
    }
}

/// Lookup table from file names and extensions to `Language`.
public struct LanguageRegistry: Sendable {
    private let byExtension: [String: Language]
    private let byFileName: [String: Language]

    /// The languages planned for M1.
    public static let standard = LanguageRegistry(entries: [
        (Language(id: "swift", displayName: "Swift"), ["swift"], []),
        (Language(id: "c", displayName: "C"), ["c", "h"], []),
        (Language(id: "cpp", displayName: "C++"), ["cc", "cpp", "cxx", "hpp", "hh", "hxx", "mm"], []),
        (Language(id: "objc", displayName: "Objective-C"), ["m"], []),
        (Language(id: "python", displayName: "Python"), ["py", "pyi"], []),
        (Language(id: "javascript", displayName: "JavaScript"), ["js", "mjs", "cjs", "jsx"], []),
        (Language(id: "typescript", displayName: "TypeScript"), ["ts", "mts", "cts", "tsx"], []),
        (Language(id: "rust", displayName: "Rust"), ["rs"], []),
        (Language(id: "go", displayName: "Go"), ["go"], []),
        (Language(id: "json", displayName: "JSON"), ["json"], []),
        (Language(id: "yaml", displayName: "YAML"), ["yml", "yaml"], []),
        (Language(id: "markdown", displayName: "Markdown"), ["md", "markdown"], []),
        (Language(id: "bash", displayName: "Shell"), ["sh", "bash", "zsh"], []),
        (Language(id: "make", displayName: "Makefile"), ["mk"], ["Makefile", "GNUmakefile"]),
    ])

    public init(entries: [(Language, [String], [String])]) {
        var ext: [String: Language] = [:], names: [String: Language] = [:]
        for (lang, exts, files) in entries {
            for e in exts { ext[e] = lang }
            for f in files { names[f] = lang }
        }
        byExtension = ext
        byFileName = names
    }

    /// Returns the language for a repository-relative path, or `nil` for plain text.
    public func language(forPath path: String) -> Language? {
        let name = path.split(separator: "/").last.map(String.init) ?? path
        if let l = byFileName[name] { return l }
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return nil }
        return byExtension[name[name.index(after: dot)...].lowercased()]
    }
}
