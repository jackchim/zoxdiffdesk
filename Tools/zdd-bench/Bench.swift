import DiffCore
import Foundation
import GitKit

// zdd-bench — M0-04 comparison harness.
//
//   zdd-bench compare --repo <path> [--count 2000] [--rev HEAD] [--report <file>]
//
// For each of the last <count> commits (first-parent diff, or root), runs the same hardened
// `git diff-tree` the app uses, parses the bytes with DiffStreamParser, re-serialises them and
// requires a byte-for-byte match. It also checks line-number and split-view invariants, and
// (M1-04) that per-file paths and +/− counts agree with `git diff-tree --numstat`.
// Exit status is 1 when any commit fails; the report lists a reproduction command for each.

struct Failure { let commit: String; let parent: String?; let reason: String }

func usage() -> Never {
    FileHandle.standardError.write(Data("usage: zdd-bench compare --repo <path> [--count N] [--rev REV] [--report FILE]\n       zdd-bench micro\n       zdd-bench repo --repo <path> --name <label> [--runs N] [--json FILE] [--worktree]\n".utf8))
    exit(2)
}

func checkInvariants(_ result: DiffResult) -> String? {
    for file in result.files {
        for hunk in file.hunks {
            var old = hunk.oldStart, new = hunk.newStart
            var o = 0, n = 0
            for line in hunk.lines {
                switch line.kind {
                case .context:
                    guard line.oldNumber == old, line.newNumber == new else { return "context numbering in \(file.newPath?.description ?? "?")" }
                    old += 1; new += 1; o += 1; n += 1
                case .deletion:
                    guard line.oldNumber == old, line.newNumber == nil else { return "deletion numbering" }
                    old += 1; o += 1
                case .addition:
                    guard line.newNumber == new, line.oldNumber == nil else { return "addition numbering" }
                    new += 1; n += 1
                }
            }
            guard o == hunk.oldCount, n == hunk.newCount else { return "hunk counts in \(file.newPath?.description ?? "?")" }
            let rows = SplitAligner.rows(hunk)
            let left = rows.compactMap(\.left).count, right = rows.compactMap(\.right).count
            guard left == o, right == n, rows.count >= max(o, n) else { return "split alignment" }
        }
    }
    return nil
}

@main
struct Bench {
    static func main() async {
        var args = CommandLine.arguments.dropFirst()
        let command = args.popFirst()
        if command == "micro" { exit(await Micro.run() ? 0 : 1) }
        if command == "repo" { exit(await RepoBench.run(args) ? 0 : 1) }
        guard command == "compare" else { usage() }
        var repo: String?, count = 2000, rev = "HEAD", reportPath: String?
        while let a = args.popFirst() {
            switch a {
            case "--repo": repo = args.popFirst()
            case "--count": count = args.popFirst().flatMap(Int.init) ?? count
            case "--rev": rev = args.popFirst() ?? rev
            case "--report": reportPath = args.popFirst()
            default: usage()
            }
        }
        guard let repo else { usage() }
        let url = URL(fileURLWithPath: repo)
        do {
            let git = try await GitLocator().locate()
            let backend = CLIGitBackend(git: git, repo: url)
            let commits = try await backend.log([rev], paths: [], skip: 0, limit: count)
            var failures: [Failure] = []
            var files = 0, lines = 0, bytes = 0, renames = 0, binaries = 0, modeChanges = 0
            let start = ContinuousClock.now
            let options = DiffOptions()
            for c in commits {
                let args = CLIGitBackend.diffTreeArguments(from: c.parents.first, to: c.oid, options: options)
                do {
                    let raw = try await backend.runner.run(args)
                    bytes += raw.count
                    let result = try DiffStreamParser.parse(raw)
                    files += result.files.count
                    lines += result.files.reduce(0) { $0 + $1.hunks.reduce(0) { $0 + $1.lines.count } }
                    if DiffSerializer.serialize(result) != Array(raw) {
                        failures.append(Failure(commit: c.oid.hex, parent: c.parents.first?.hex, reason: "round trip differs"))
                    } else if let why = checkInvariants(result) {
                        failures.append(Failure(commit: c.oid.hex, parent: c.parents.first?.hex, reason: why))
                    } else {
                        // M1-04: renames, binaries and mode changes checked against git's own counts.
                        let statArgs = CLIGitBackend.numstatArguments(from: c.parents.first, to: c.oid, options: options)
                        let git = try DiffStat.parse(try await backend.runner.run(statArgs))
                        if let why = DiffStat.mismatch(parsed: DiffStat.from(result), git: git) {
                            failures.append(Failure(commit: c.oid.hex, parent: c.parents.first?.hex, reason: why))
                        }
                        renames += result.rawEntries.filter { if case .renamed = $0.status { true } else { false } }.count
                        binaries += result.files.filter(\.isBinary).count
                        modeChanges += result.rawEntries.filter { $0.oldMode != $0.newMode && $0.oldMode != "000000" && $0.newMode != "000000" }.count
                    }
                } catch {
                    failures.append(Failure(commit: c.oid.hex, parent: c.parents.first?.hex, reason: "\(error)"))
                }
            }
            let elapsed = ContinuousClock.now - start
            var report = """
            # zdd-bench compare
            repository: \(url.path)
            git: \(git.version)
            commits: \(commits.count)  files: \(files)  diff lines: \(lines)  bytes: \(bytes)
            checked against --numstat: renames \(renames), binary files \(binaries), mode changes \(modeChanges)
            elapsed: \(elapsed)
            failures: \(failures.count)

            """
            for f in failures {
                let pair = f.parent.map { "\($0) \(f.commit)" } ?? "--root \(f.commit)"
                report += "- \(f.commit): \(f.reason)\n  repro: git -C \(url.path) diff-tree -p --raw -z --no-commit-id --full-index --no-ext-diff --no-textconv -M50% --diff-algorithm=histogram -U3 \(pair) --\n"
            }
            print(report)
            if let reportPath { try? report.write(toFile: reportPath, atomically: true, encoding: .utf8) }
            exit(failures.isEmpty && !commits.isEmpty ? 0 : 1)
        } catch {
            FileHandle.standardError.write(Data("zdd-bench: \(error)\n".utf8))
            exit(1)
        }
    }
}
