import DiffCore
import Foundation
import Testing
@testable import GitKit
import TestSupport

/// M1-04: renames, binary files, mode and type changes, gitlinks and awkward paths are parsed
/// the way git sees them. Expected values come from git itself (`--numstat`, `--raw`).
@Suite(.timeLimit(.minutes(2)))
struct DiffShapesTests {
    /// Parses one commit and checks it against `--numstat`; returns the files.
    static func checked(_ b: CLIGitBackend, _ commit: String) async throws -> [FileDiff] {
        let c = try #require(ObjectID(hex: commit))
        let parent = try await b.log([commit], paths: [], skip: 0, limit: 1).first?.parents.first
        let raw = try await b.runner.run(CLIGitBackend.diffTreeArguments(from: parent, to: c, options: DiffOptions()))
        let result = try DiffStreamParser.parse(raw)
        #expect(DiffSerializer.serialize(result) == Array(raw), "round trip")
        let git = try DiffStat.parse(try await b.runner.run(CLIGitBackend.numstatArguments(from: parent, to: c, options: DiffOptions())))
        let why = DiffStat.mismatch(parsed: DiffStat.from(result), git: git)
        #expect(why == nil, "\(why ?? "")")
        // The streaming path yields the same files as the one-shot parse.
        let streamed = try await b.collect(b.diff(from: parent, to: c, options: DiffOptions()))
        #expect(streamed == result.files)
        return result.files
    }

    static func file(_ files: [FileDiff], _ path: String) throws -> FileDiff {
        try #require(files.first { $0.newPath == GitPath(path) }, "no \(path) in \(files.map { $0.newPath?.description ?? "?" })")
    }

    @Test func everyShapeAgreesWithNumstat() async throws {
        let repo = try TestRepo()
        try repo.write("a.txt", lines: 1...100)
        try repo.write("bin.dat", data: Data((0..<2048).map { UInt8(($0 * 7) % 256) }))
        try repo.write("script.sh", "echo hi\n")
        try repo.write("becomes-link", "plain file\n")
        try repo.write("gone.txt", "bye\n")
        try repo.write("crlf.txt", "one\r\ntwo\r\n")
        try repo.write("tab\there \"q\".txt", "quoted path\n")
        let root = try repo.commit("init")

        let b = try await backend(repo)
        let first = try await Self.checked(b, root)
        #expect(first.count == 7)
        #expect(try Self.file(first, "bin.dat").isBinary)
        #expect(try Self.file(first, "tab\there \"q\".txt").status == .added)

        try repo.move("a.txt", to: "dir/b.txt")
        var text = (1...100).map { "line \($0)\n" }
        text[9] = "changed\n"
        try repo.write("dir/b.txt", text.joined())
        try repo.write("bin.dat", data: Data((0..<2048).map { UInt8(($0 * 13) % 256) }))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: repo.file("script.sh").path)
        try repo.remove("becomes-link")
        try FileManager.default.createSymbolicLink(atPath: repo.file("becomes-link").path, withDestinationPath: "script.sh")
        try repo.remove("gone.txt")
        try repo.write("empty", "")
        try repo.write("crlf.txt", "one\r\nTWO\r\nthree")      // no newline at end
        let second = try await Self.checked(b, try repo.commit("shapes"))

        let renamed = try Self.file(second, "dir/b.txt")
        guard case .renamed? = renamed.status else { Issue.record("not a rename: \(String(describing: renamed.status))"); return }
        #expect(renamed.oldPath == GitPath("a.txt"))
        #expect(renamed.additions == 1 && renamed.deletions == 1)
        #expect(try Self.file(second, "bin.dat").isBinary)
        let mode = try Self.file(second, "script.sh")
        #expect(mode.raw?.oldMode == "100644" && mode.raw?.newMode == "100755" && mode.hunks.isEmpty)
        let link = second.filter { $0.newPath == GitPath("becomes-link") }
        #expect(link.count == 2 && link.allSatisfy { $0.status == .typeChanged })
        #expect(try Self.file(second, "empty").status == .added)
        #expect(second.contains { $0.status == .deleted && $0.oldPath == GitPath("gone.txt") })
        let crlf = try Self.file(second, "crlf.txt")
        #expect(crlf.hunks.last?.lines.last?.noNewlineAtEnd == true)

        // A gitlink (submodule entry) added straight to the index.
        let head = try repo.head()
        try repo.run(["update-index", "--add", "--cacheinfo", "160000,\(head),vendor/sub"])
        try repo.run(["commit", "-q", "-m", "gitlink"], env: ["GIT_AUTHOR_DATE": "1700009999 +0000",
                                                              "GIT_COMMITTER_DATE": "1700009999 +0000"])
        let third = try await Self.checked(b, try repo.head())
        let sub = try Self.file(third, "vendor/sub")
        #expect(sub.raw?.newMode == "160000")
        #expect(sub.additions == 1)
    }

    @Test func numstatParsing() throws {
        let z = Array("3\t1\tsrc/a.c\u{0}-\t-\tlogo.png\u{0}0\t0\t\u{0}old name\u{0}new name\u{0}".utf8)
        let s = try DiffStat.parse(z)
        #expect(s == [
            DiffStat(oldPath: GitPath("src/a.c"), newPath: GitPath("src/a.c"), additions: 3, deletions: 1),
            DiffStat(oldPath: GitPath("logo.png"), newPath: GitPath("logo.png"), additions: nil, deletions: nil),
            DiffStat(oldPath: GitPath("old name"), newPath: GitPath("new name"), additions: 0, deletions: 0),
        ])
        #expect(s[1].isBinary)
        #expect(throws: DiffStat.ParseError.self) { try DiffStat.parse(Array("x\ty\n".utf8)) }
    }
}
