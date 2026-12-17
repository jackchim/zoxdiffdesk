import DiffCore
import Foundation
@testable import GitKit
import TestSupport
import Testing

/// M1-27: the `working-tree-encoding` attribute, read from the commit being reviewed.
struct EncodingTests {
    @Test func checkAttrParsing() {
        let z = Data("a.txt\u{0}working-tree-encoding\u{0}GB18030\u{0}b.c\u{0}working-tree-encoding\u{0}unspecified\u{0}".utf8)
        #expect(CLIGitBackend.parseCheckAttr(z) == ["a.txt": "GB18030"])
        #expect(CLIGitBackend.parseCheckAttr(Data()).isEmpty)
    }

    @Test func attributeFromTheCommit() async throws {
        let repo = try TestRepo()
        try repo.write(".gitattributes", "*.txt working-tree-encoding=ISO-8859-1\n")
        try repo.write("a.txt", data: Data([0x63, 0x61, 0x66, 0xE9, 0x0A]))   // "café" in Latin-1
        try repo.write("b.c", "int x;\n")
        let commit = try #require(ObjectID(hex: try repo.commit("one")))
        let b = CLIGitBackend(git: try await locateGit(), repo: repo.url)
        let attrs = try await b.workingTreeEncodings(paths: ["a.txt", "b.c"], at: commit)
        #expect(attrs == ["a.txt": "ISO-8859-1"])

        // git stored the file as UTF-8, so the blob decodes as UTF-8 even with the attribute.
        let blob = try await b.runner.run(["cat-file", "blob", "\(commit.hex):a.txt"])
        #expect(Array(blob) == Array("café\n".utf8))
        let e = TextDecoding(candidates: []).detect(Array(blob), attribute: attrs["a.txt"])
        #expect(e.source == .attribute && e.encoding == .utf8)
        #expect(TextDecoding.decode(Array(blob), as: e) == "café\n")
    }
}
