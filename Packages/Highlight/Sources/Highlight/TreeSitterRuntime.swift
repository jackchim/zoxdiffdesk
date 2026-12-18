import SwiftTreeSitter

/// Links the tree-sitter runtime (decision D4) on every platform we build. The grammars and
/// the highlighting actor (`Highlighter`, M1-07) use the C library directly.
public enum TreeSitterRuntime {
    /// Parses `text` with no grammar set. Tree-sitter refuses and returns no tree, which is
    /// what the smoke test checks.
    public static func parsesWithoutGrammar(_ text: String) -> Bool {
        let parser = Parser()
        return parser.parse(text) == nil
    }
}
