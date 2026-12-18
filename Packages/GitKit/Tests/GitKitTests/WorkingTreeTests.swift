import DiffCore
import Foundation
import Testing
@testable import GitKit
import TestSupport

/// M2-01: untracked files are listed as git lists them and shown as new files the way
/// `git diff --no-index /dev/null <file>` shows them.
@Suite(.timeLimit(.minutes(2)))
struct WorkingTreeTests {
    /// The parts of a new-file patch that must agree with git: the mode line and everything
    /// from the hunk header (or the "Binary files" line) to the end.
    static func shape(_ patch: [UInt8]) -> [String] {
        let lines = patch.split(separator: 0x0A, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        var out = lines.filter { $0.hasPrefix("new file mode ") }
        if let i = lines.firstIndex(where: { $0.hasPrefix("@@ ") || $0.hasPrefix("Binary files ") }) {
            out += lines[i...].filter { !$0.isEmpty }
        }
        return out
    }

    @Test func untrackedFilesMatchGitNoIndex() async throws {
        let repo = try TestRepo()
        try repo.write("tracked.txt", "kept\n")
        try repo.write(".gitignore", "*.log\nbuild/\n")
        _ = try repo.commit("init")

        try repo.write("notes.txt", "one\ntwo\nthree\n")
        try repo.write("no-newline.txt", "last line")
        try repo.write("crlf.txt", "a\r\nb\r\n")
        try repo.write("blank-line.txt", "\n")
        try repo.write("empty.txt", "")
        try repo.write("dir/deeper/nested.swift", "let x = 1\n")
        try repo.write("tab\there \"q\".txt", "quoted\n")
        try repo.write("image.bin", data: Data([0x89, 0x50, 0x00, 0x01, 0x02]))
        try repo.write("run.sh", "#!/bin/sh\necho hi\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: repo.file("run.sh").path)
        try FileManager.default.createSymbolicLink(atPath: repo.file("link").path, withDestinationPath: "notes.txt")
        try repo.write("ignored.log", "x\n")
        try repo.write("build/out.o", "x\n")

        let b = try await backend(repo)
        let listed = try await b.untrackedFiles()
        let names = Set(listed.map(\.description))
        let git = try repo.run(["ls-files", "-z", "--others", "--exclude-standard"])
            .split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
        #expect(names == Set(git))
        #expect(!names.contains("ignored.log") && !names.contains("build/out.o"))
        #expect(names.contains("dir/deeper/nested.swift"))

        let files = try await b.collect(b.untrackedDiff(listed, options: DiffOptions()))
        #expect(files.count == listed.count)
        for f in files {
            let path = try #require(f.newPath)
            #expect(f.status == .added)
            let (status, out, err) = try TestRepo.exec(repo.git, ["-c", "core.quotePath=false", "diff", "--no-index", "--no-ext-diff",
                                                                  "--no-textconv", "--full-index", "--", "/dev/null", path.description],
                                                       cwd: repo.url)
            #expect(status == 1, "\(path): \(String(decoding: err, as: UTF8.self))")
            let ours = UntrackedPatch.bytes(path: path, contents: Self.contents(of: f), mode: Self.mode(of: f), binary: f.isBinary)
            #expect(Self.shape(ours) == Self.shape(Array(out)), "\(path)")
        }
        let notes = try DiffShapesTests.file(files, "notes.txt")
        #expect(notes.additions == 3)
        #expect(try DiffShapesTests.file(files, "no-newline.txt").hunks.first?.lines.last?.noNewlineAtEnd == true)
        #expect(try DiffShapesTests.file(files, "image.bin").isBinary)
        #expect(try DiffShapesTests.file(files, "run.sh").raw?.newMode == "100755")
        #expect(try DiffShapesTests.file(files, "link").raw?.newMode == "120000")
        #expect(try DiffShapesTests.file(files, "empty.txt").hunks.isEmpty)
    }

    /// The lines of a parsed new file, joined back into its bytes; a binary file only needs to
    /// be non-empty for its patch to have the "Binary files" line.
    static func contents(of f: FileDiff) -> [UInt8] {
        if f.isBinary { return [0] }
        var out: [UInt8] = []
        for l in f.hunks.flatMap(\.lines) {
            out += f.text(of: l)
            if !l.noNewlineAtEnd { out.append(0x0A) }
        }
        return out
    }

    static func mode(of f: FileDiff) -> UntrackedPatch.Mode {
        UntrackedPatch.Mode(rawValue: f.raw?.newMode ?? "") ?? .regular
    }

    @Test func attributesNestedRepositoriesAndDeletedFiles() async throws {
        let repo = try TestRepo()
        try repo.write(".gitattributes", "*.dat binary\n")
        _ = try repo.commit("init")
        try repo.write("table.dat", "plain text, but marked binary\n")
        let nested = try TestRepo()
        try nested.write("inner.txt", "x\n")
        _ = try nested.commit("inner")
        try FileManager.default.moveItem(at: nested.url, to: repo.file("vendor"))
        defer { try? FileManager.default.moveItem(at: repo.file("vendor"), to: nested.url) }

        let b = try await backend(repo)
        let listed = try await b.untrackedFiles()
        #expect(Set(listed.map(\.description)) == ["table.dat", "vendor/"])
        let gone = GitPath("deleted-meanwhile.txt")
        let files = try await b.collect(b.untrackedDiff(listed + [gone], options: DiffOptions()))
        #expect(files.count == 2)
        #expect(try DiffShapesTests.file(files, "table.dat").isBinary)
        let vendor = try DiffShapesTests.file(files, "vendor")
        #expect(vendor.raw?.newMode == "160000")
        #expect(vendor.hunks.isEmpty)
    }

    @Test func patchShapes() throws {
        let one = try UntrackedPatch.file(path: GitPath("a"), contents: Array("x\n".utf8), mode: .regular, binary: false)
        #expect(one.hunks.count == 1)
        #expect(one.hunks[0].newStart == 1 && one.hunks[0].newCount == 1 && one.hunks[0].oldCount == 0)
        let sha256 = try UntrackedPatch.file(path: GitPath("a"), contents: Array("x\ny".utf8), mode: .regular, binary: false, oidLength: 64)
        #expect(sha256.raw?.newOID.count == 64)
        #expect(sha256.additions == 2)
        #expect(UntrackedPatch.looksBinary([1, 2, 0]))
        #expect(!UntrackedPatch.looksBinary(Array(repeating: 1, count: 8000) + [0]))
    }

    /// M2-03 / US-12: `main...feature` is the diff from the merge base to `feature`, the same
    /// files and counts as `git diff --numstat main...feature`.
    @Test func testUS12_rangeDiffMatchesGitThreeDot() async throws {
        let repo = try TestRepo()
        try repo.write("shared.txt", lines: 1...20)
        _ = try repo.commit("base")
        _ = try repo.run(["switch", "-q", "-c", "feature"])
        try repo.write("feature.txt", "one\n")
        _ = try repo.commit("f1")
        try repo.write("shared.txt", (1...20).map { $0 == 5 ? "five\n" : "line \($0)\n" }.joined())
        _ = try repo.commit("f2")
        try repo.write("feature.txt", "one\ntwo\n")
        _ = try repo.commit("f3")
        _ = try repo.run(["switch", "-q", "main"])
        try repo.write("main-only.txt", "m\n")
        _ = try repo.commit("main moves on")

        let b = try await backend(repo)
        let base = try await b.resolve("main"), head = try await b.resolve("feature")
        let mb = try #require(try await b.mergeBase(base, head))
        #expect(mb.hex == (try repo.output(["merge-base", "main", "feature"])).trimmingCharacters(in: .whitespacesAndNewlines))
        let files = try await b.collect(b.diff(from: mb, to: head, options: DiffOptions()))
        let ours = files.map { "\($0.newPath ?? GitPath("")) +\($0.additions) -\($0.deletions)" }.sorted()
        let theirs = try DiffStat.parse(try repo.run(["diff", "--numstat", "-z", "--no-ext-diff", "--no-textconv", "main...feature"]))
            .map { "\($0.newPath) +\($0.additions ?? -1) -\($0.deletions ?? -1)" }.sorted()
        #expect(ours == theirs)
        #expect(!ours.contains { $0.hasPrefix("main-only.txt") })

        let orphan = try TestRepo()
        try orphan.write("x", "x\n")
        let other = try #require(ObjectID(hex: try orphan.commit("unrelated")))
        _ = try repo.run(["fetch", "-q", orphan.url.path, "main:refs/heads/unrelated"])
        #expect(try await b.mergeBase(base, other) == nil)
    }
}
