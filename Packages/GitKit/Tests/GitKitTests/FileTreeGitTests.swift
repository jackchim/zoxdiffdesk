import DiffCore
import Foundation
import Testing
@testable import GitKit
import TestSupport

/// M1-13 and M1-18 against git itself, on every made repository (M1-21).
@Suite(.timeLimit(.minutes(5)))
struct FileTreeGitTests {
    /// US-03: status letters and +n/−m in the file tree match `git diff-tree --name-status`
    /// and `--numstat` for every commit.
    @Test func treeMatchesNameStatusAndNumstat() async throws {
        var checked = 0
        for (name, kind) in try MadeRepos.manifest() where kind == "history" {
            let b = try await MadeRepos.backend(name)
            for c in try await MadeRepos.commits(b) {
                let oid = try #require(ObjectID(hex: c))
                let parent = try await b.log([c], paths: [], skip: 0, limit: 1).first?.parents.first
                let files = try await b.collect(b.diff(from: parent, to: oid, options: DiffOptions()))
                let tree = FileTree(files: files)
                let ours = tree.leaves.map { n in
                    "\(n.status.map(String.init) ?? "?") \(n.oldPath.map { $0 + " -> " } ?? "")\(n.path) "
                        + (n.isBinary ? "bin" : "+\(n.additions) -\(n.deletions)")
                }.sorted()
                let theirs = try await Self.gitView(b, parent: parent, commit: oid).sorted()
                #expect(ours == theirs, "\(name) \(c)")
                #expect(tree.fileCount == theirs.count)
                checked += 1
            }
        }
        #expect(checked >= 30)
    }

    /// git's own view of a commit in the same shape as the tree's leaves.
    static func gitView(_ b: CLIGitBackend, parent: ObjectID?, commit: ObjectID) async throws -> [String] {
        let patchArgs = CLIGitBackend.diffTreeArguments(from: parent, to: commit, options: DiffOptions())
        var nameArgs = patchArgs.filter { $0 != "-p" && $0 != "--raw" }
        // Without -p, diff-tree no longer recurses into directories by itself.
        nameArgs.insert(contentsOf: ["--name-status", "-r"], at: 1)
        let tokens = try await b.runner.run(nameArgs).split(separator: 0, omittingEmptySubsequences: false).map {
            String(decoding: $0, as: UTF8.self)
        }
        let stats = try DiffStat.parse(try await b.runner.run(CLIGitBackend.numstatArguments(from: parent, to: commit, options: DiffOptions())))
        var out: [String] = []
        var i = 0, s = 0
        while i < tokens.count, !tokens[i].isEmpty {
            let letter = String(tokens[i].prefix(1))
            let two = letter == "R" || letter == "C"
            let old = tokens[i + 1]
            let new = two ? tokens[i + 2] : old
            let stat = s < stats.count ? stats[s] : nil
            s += 1
            // An exact rename of a binary file has no content in the patch: git's `- -` there
            // means "unchanged", which the tree shows as +0 -0 (see DiffStat.mismatch).
            let exact = two && tokens[i].dropFirst() == "100"
            let counts = stat.map {
                $0.isBinary ? (exact ? "+0 -0" : "bin") : "+\($0.additions ?? 0) -\($0.deletions ?? 0)"
            } ?? "?"
            out.append("\(letter) \(two ? old + " -> " : "")\(new) \(counts)")
            i += two ? 3 : 2
        }
        return out
    }

    /// US-06: revealing every gap of a file gives exactly the lines `git diff -U<huge>` shows,
    /// with the same numbers, up to the end of the last original hunk.
    @Test func expandingEveryGapMatchesGit() async throws {
        var files = 0
        for (name, kind) in try MadeRepos.manifest() where kind == "history" {
            let b = try await MadeRepos.backend(name)
            for c in try await MadeRepos.commits(b) {
                let oid = try #require(ObjectID(hex: c))
                let parent = try await b.log([c], paths: [], skip: 0, limit: 1).first?.parents.first
                guard let parent else { continue }
                for f in try await b.collect(b.diff(from: parent, to: oid, options: DiffOptions()))
                where f.status == .modified && !f.isBinary && !DisplayRowBuilder().gaps(in: f).isEmpty {
                    let path = try #require(f.newPath?.utf8String)
                    let newOID = try #require(f.raw.flatMap { ObjectID(hex: $0.newOID) })
                    let newSide = ContextExpansion.lines(of: Array(try await b.blob(newOID)))
                    let expanded = ContextExpansion.expandAll(f, newSide: newSide)
                    #expect(DisplayRowBuilder().gaps(in: expanded).isEmpty, "\(name) \(path)")

                    let full = try await b.runner.run(["diff-tree", "-p", "-U100000000", "--no-commit-id", "--no-ext-diff",
                                                       "--no-textconv", "--no-renames", parent.hex, c, "--", ":(literal)" + path])
                    let git = try #require(try DiffStreamParser.parse(full).files.first)
                    let last = try #require(f.hunks.last)
                    let end = (last.newCount == 0 ? last.newStart + 1 : last.newStart) + last.newCount
                    func shape(_ d: FileDiff) -> [String] {
                        d.hunks.flatMap(\.lines).filter { $0.kind != .context || ($0.newNumber ?? 0) < end }.map {
                            "\($0.kind.rawValue) \($0.oldNumber ?? 0) \($0.newNumber ?? 0) " + String(decoding: d.text(of: $0), as: UTF8.self)
                        }
                    }
                    #expect(shape(expanded) == shape(git), "\(name) \(c) \(path)")
                    files += 1
                }
            }
        }
        #expect(files >= 3)
    }
}
