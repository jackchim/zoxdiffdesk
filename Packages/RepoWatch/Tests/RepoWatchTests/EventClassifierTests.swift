import Testing
import RepoWatch

struct EventClassifierTests {
    @Test func classifiesAnOrdinaryRepository() {
        let c = EventClassifier(layout: RepoLayout(topLevel: "/r", gitDir: "/r/.git", commonDir: "/r/.git/"))
        #expect(c.classify("/r/src/main.swift") == .worktreeChanged)
        #expect(c.classify("/r/.gitignore") == .worktreeChanged)
        #expect(c.classify("/r/.git/index") == .indexChanged)
        #expect(c.classify("/r/.git/index.lock") == nil)
        #expect(c.classify("/r/.git/refs/heads/main") == .refsChanged)
        #expect(c.classify("/r/.git/refs/heads/main.lock") == nil)
        #expect(c.classify("/r/.git/packed-refs") == .refsChanged)
        #expect(c.classify("/r/.git/objects/ab/cdef") == nil)
        #expect(c.classify("/r/.git/logs/HEAD") == nil)
        #expect(c.classify("/r/.git/HEAD") == .headMoved)
        #expect(c.classify("/r/.git/COMMIT_EDITMSG") == nil)
        #expect(c.classify("/r/vendor/lib/.git/HEAD") == nil)
        #expect(c.classify("/elsewhere/file") == nil)
        #expect(c.classify("/r2/file") == nil)
        #expect(c.classify(batch: ["/r/.git/index.lock", "/r/.git/objects/x", "/r/a.txt", "/r/.git/index"]) == [.worktreeChanged, .indexChanged])
    }

    @Test func classifiesALinkedWorktree() {
        let c = EventClassifier(layout: RepoLayout(topLevel: "/wt", gitDir: "/main/.git/worktrees/wt", commonDir: "/main/.git"))
        #expect(c.classify("/main/.git/worktrees/wt/HEAD") == .headMoved)
        #expect(c.classify("/main/.git/worktrees/wt/index") == .indexChanged)
        #expect(c.classify("/main/.git/refs/heads/feature") == .refsChanged)
        // The main worktree's own HEAD and index are not this worktree's.
        #expect(c.classify("/main/.git/HEAD") == nil)
        #expect(c.classify("/main/.git/index") == nil)
        #expect(c.classify("/wt/file.txt") == .worktreeChanged)
        #expect(c.classify("/wt/.git") == nil)
    }
}
