import Testing
import Highlight

struct LanguageRegistryTests {
    @Test func picksByExtensionAndName() {
        let r = LanguageRegistry.standard
        #expect(r.language(forPath: "Sources/App/main.swift")?.id == "swift")
        #expect(r.language(forPath: "web/App.TSX")?.id == "typescript")
        #expect(r.language(forPath: "build/Makefile")?.id == "make")
        #expect(r.language(forPath: ".gitignore") == nil)
        #expect(r.language(forPath: "README") == nil)
    }
}

struct TreeSitterRuntimeTests {
    @Test func runtimeLinks() {
        #expect(TreeSitterRuntime.parsesWithoutGrammar("let x = 1"))
    }
}
