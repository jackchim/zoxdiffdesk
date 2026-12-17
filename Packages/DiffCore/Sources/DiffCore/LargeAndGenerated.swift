import Foundation

/// Which files the diff folds or holds back by default (M2-06, design plan §6.2 and §7.3).
public enum DiffDefaults {
    /// A file with more changed lines than this shows the "load large diff" card (§6.2).
    public static let largeChangedLines = 5_000
    /// A file whose patch is bigger than this shows the card too (§6.2: 2 MB).
    public static let largePatchBytes = 2 << 20

    /// True when a file's diff is held back until the user asks for it.
    public static func isLarge(_ file: FileDiff) -> Bool {
        !file.isBinary && (file.additions + file.deletions > largeChangedLines || file.storage.count > largePatchBytes)
    }

    /// Lock files that tools write; they are folded unless `.gitattributes` says
    /// `-linguist-generated` (§7.3).
    public static let lockFileNames: Set<String> = [
        "package-lock.json", "npm-shrinkwrap.json", "yarn.lock", "pnpm-lock.yaml", "bun.lockb",
        "Cargo.lock", "Gemfile.lock", "Podfile.lock", "composer.lock", "poetry.lock", "Pipfile.lock",
        "uv.lock", "go.sum", "Package.resolved", "flake.lock", "mix.lock", "pubspec.lock",
        "packages.lock.json", "gradle.lockfile",
    ]

    /// True when a file is folded as generated: `linguist-generated` decides when the
    /// repository sets it either way; otherwise lock files are generated.
    public static func isGenerated(path: String, attribute: Bool?) -> Bool {
        if let attribute { return attribute }
        let name = path.split(separator: "/").last.map(String.init) ?? path
        return lockFileNames.contains(name)
    }
}
