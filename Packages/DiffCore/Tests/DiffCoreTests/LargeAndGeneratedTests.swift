import Testing
import DiffCore

struct LargeAndGeneratedTests {
    @Test func lockFilesAreGeneratedUnlessTheRepositorySaysOtherwise() {
        #expect(DiffDefaults.isGenerated(path: "web/package-lock.json", attribute: nil))
        #expect(DiffDefaults.isGenerated(path: "Cargo.lock", attribute: nil))
        #expect(!DiffDefaults.isGenerated(path: "Cargo.lock", attribute: false))
        #expect(DiffDefaults.isGenerated(path: "gen/api.c", attribute: true))
        #expect(!DiffDefaults.isGenerated(path: "src/lock.swift", attribute: nil))
        #expect(!DiffDefaults.isGenerated(path: "yarn.lock.md", attribute: nil))
    }

    @Test func largeByLinesOrBytes() throws {
        func patch(lines: Int, width: Int) throws -> FileDiff {
            let text = String(repeating: String(repeating: "x", count: width) + "\n", count: lines)
            return try UntrackedPatch.file(path: GitPath("f.txt"), contents: Array(text.utf8), mode: .regular, binary: false)
        }
        #expect(!DiffDefaults.isLarge(try patch(lines: 5_000, width: 10)))
        #expect(DiffDefaults.isLarge(try patch(lines: 5_001, width: 10)))
        #expect(DiffDefaults.isLarge(try patch(lines: 1_000, width: 2_200)))
    }
}
