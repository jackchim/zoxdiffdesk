import Foundation

/// Which files the diff folds or holds back by default (M2-06, design plan §6.2 and §7.3).
public enum DiffDefaults {
    /// A file with more changed lines than this shows the "load large diff" card (§6.2).
    public static let largeChangedLines = 5_000
    /// A file whose patch is bigger than this shows the card too (§6.2: 2 MB).
    public static let largePatchBytes = 2 << 20

    /// True when a file's diff is held back until the user asks for it.
    public static func isLarge(_ file: FileDiff) -> Bool {
        file.deferred != nil || (!file.isBinary && LargeFileLimit.standard.isExceeded(
            changedLines: file.additions + file.deletions, patchBytes: file.storage.count))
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

/// When the parser stops keeping a file's lines (design plan §6.2). The default matches
/// `DiffDefaults.isLarge`, so every deferred file is also held back on screen.
public struct LargeFileLimit: Hashable, Sendable {
    public var changedLines: Int
    public var patchBytes: Int

    public init(changedLines: Int, patchBytes: Int) {
        self.changedLines = changedLines; self.patchBytes = patchBytes
    }

    /// Over 5,000 changed lines or a 2 MB patch.
    public static let standard = LargeFileLimit(changedLines: DiffDefaults.largeChangedLines,
                                                patchBytes: DiffDefaults.largePatchBytes)

    /// True once either count is past its limit.
    public func isExceeded(changedLines: Int, patchBytes: Int) -> Bool {
        changedLines > self.changedLines || patchBytes > self.patchBytes
    }
}

extension FileDiff {
    /// The file with its lines parsed, for a file the parser deferred; any other file is
    /// returned as it is. Slow for a big file, so call it off the main thread.
    public func loadingDeferredLines() throws -> FileDiff {
        guard deferred != nil else { return self }
        var parser = DiffStreamParser()
        var parsed = try parser.feed(storage)
        parsed += try parser.finish()
        guard parsed.count == 1, let body = parsed.first, body.hunks.count == hunks.count else {
            throw DiffParseError.unexpectedLine("deferred file body")
        }
        var out = self
        out.hunks = body.hunks
        out.headerRanges = body.headerRanges
        out.isBinary = body.isBinary
        out.deferred = nil
        return out
    }
}
