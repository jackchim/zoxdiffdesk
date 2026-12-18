import Testing
import DiffCore
import ReviewStore

struct ReviewKeyTests {
    @Test func keyFollowsBlobs() throws {
        let patch = Array(":100644 100644 \(String(repeating: "1", count: 40)) \(String(repeating: "2", count: 40)) M\u{0}a.txt\u{0}\u{0}diff --git a/a.txt b/a.txt\nindex 1..2 100644\n--- a/a.txt\n+++ b/a.txt\n@@ -1 +1 @@\n-x\n+y\n".utf8)
        let result = try DiffStreamParser.parse(patch)
        let file = try #require(result.files.first)
        let c = try #require(ObjectID(hex: String(repeating: "a", count: 40)))
        let key = ReviewKey(parent: nil, commit: c, file: file)
        #expect(key.path == "a.txt")
        #expect(key.oldBlob == String(repeating: "1", count: 40))
        #expect(key.newBlob == String(repeating: "2", count: 40))
        #expect(ReviewStoreSchema.version == 3)
    }
}
