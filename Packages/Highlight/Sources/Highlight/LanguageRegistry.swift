/// Maps file paths to the grammar that should highlight them.
///
/// Decides *which* language a file is; `Highlighter.grammar(forPath:)` picks the bundled
/// grammar from it.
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

    /// The languages ZoxDiffDesk recognises. Every one except Objective-C has a bundled grammar
    /// (M1-07, M3-09); Objective-C files are shown as plain text.
    public static let standard = LanguageRegistry(entries: [
        (Language(id: "swift", displayName: "Swift"), ["swift"], []),
        (Language(id: "c", displayName: "C"), ["c", "h"], []),
        (Language(id: "cpp", displayName: "C++"),
         ["cc", "cpp", "cxx", "c++", "hpp", "hh", "hxx", "h++", "inl", "ipp", "tpp", "mm"], []),
        (Language(id: "objc", displayName: "Objective-C"), ["m"], []),
        (Language(id: "python", displayName: "Python"), ["py", "pyi"], []),
        (Language(id: "javascript", displayName: "JavaScript"), ["js", "mjs", "cjs", "jsx"], []),
        (Language(id: "typescript", displayName: "TypeScript"), ["ts", "mts", "cts", "tsx"], []),
        (Language(id: "rust", displayName: "Rust"), ["rs"], []),
        (Language(id: "go", displayName: "Go"), ["go"], []),
        (Language(id: "java", displayName: "Java"), ["java"], []),
        (Language(id: "kotlin", displayName: "Kotlin"), ["kt", "kts"], []),
        (Language(id: "json", displayName: "JSON"), ["json"], []),
        (Language(id: "yaml", displayName: "YAML"), ["yml", "yaml"], []),
        (Language(id: "toml", displayName: "TOML"), ["toml"], ["Cargo.lock"]),
        (Language(id: "markdown", displayName: "Markdown"), ["md", "markdown"], []),
        (Language(id: "html", displayName: "HTML"), ["html", "htm"], []),
        (Language(id: "css", displayName: "CSS"), ["css"], []),
        (Language(id: "sql", displayName: "SQL"), ["sql"], []),
        (Language(id: "bash", displayName: "Shell"), ["sh", "bash", "zsh"],
         [".bashrc", ".bash_profile", ".zshrc", ".profile"]),
        (Language(id: "make", displayName: "Makefile"), ["mk"], ["Makefile", "GNUmakefile", "makefile"]),
        (Language(id: "cmake", displayName: "CMake"), ["cmake"], ["CMakeLists.txt"]),
        (Language(id: "verilog", displayName: "Verilog"), ["v", "vh", "sv", "svh"], []),
        (Language(id: "devicetree", displayName: "Device Tree"), ["dts", "dtsi", "dtso", "overlay"], []),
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
