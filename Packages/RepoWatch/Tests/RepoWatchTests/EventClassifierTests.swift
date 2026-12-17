import Testing
import RepoWatch

struct EventClassifierTests {
    @Test func classifies() {
        let c = EventClassifier()
        #expect(c.classify("src/main.swift") == .worktree)
        #expect(c.classify(".git/index") == .index)
        #expect(c.classify(".git/index.lock") == .ignored)
        #expect(c.classify(".git/refs/heads/main") == .refs)
        #expect(c.classify(".git/refs/heads/main.lock") == .ignored)
        #expect(c.classify(".git/objects/ab/cdef") == .ignored)
        #expect(c.classify(".git/HEAD") == .refs)
        #expect(c.classify(".gitignore") == .worktree)
        #expect(c.classify(batch: [".git/index.lock", ".git/objects/x", "a.txt", ".git/index"]) == [.worktree, .index])
    }
}
