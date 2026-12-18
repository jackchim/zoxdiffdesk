import DiffCore
import Foundation

/// The combined diff of a merge commit (1.1-03, design plan §6.1). A separate protocol, so
/// contract C1 and the M2 extensions stay as they are.
public protocol CombinedGitBackend: GitBackend {
    /// The merge compared with all of its parents at once (`git diff-tree --cc`): only the files
    /// and hunks where the result differs from every parent, which is where a conflict was
    /// resolved or the merge itself changed something. Empty for a clean merge. Each file has
    /// `combinedParents` set. `commit` must be a merge of at most
    /// `CombinedDiffParser.maxParents` parents.
    func combinedDiff(of commit: ObjectID, options: DiffOptions) async throws -> [FileDiff]
}

extension CLIGitBackend: CombinedGitBackend {
    /// `--cc` with the same algorithm, context and whitespace setting as the first-parent diff.
    /// Rename detection does not apply to combined diffs.
    public static func combinedArguments(_ commit: ObjectID, options o: DiffOptions) -> [String] {
        var a = ["diff-tree", "--cc", "--no-commit-id", "--full-index", "--no-ext-diff", "--no-textconv",
                 "--diff-algorithm=\(o.algorithm.rawValue)", "-U\(o.context)"]
        if o.ignoreWhitespace { a.append("-w") }
        a += [commit.hex, "--"]
        return a
    }

    public func combinedDiff(of commit: ObjectID, options: DiffOptions = DiffOptions()) async throws -> [FileDiff] {
        let out = try await runner.run(Self.combinedArguments(commit, options: options))
        return try CombinedDiffParser.parse(out)
    }
}
