# Bundled tree-sitter grammars

Generated parsers (`parser.c`) and external scanners, vendored unchanged from the grammars'
npm packages so builds need no network access and no grammar toolchain. Each directory keeps
the grammar's MIT licence. The highlight queries are in `Sources/Highlight/Queries`. Where two patterns capture the same node, the later one wins (the convention the bundled queries are written for); `json.scm` was reordered to match.

| Language | npm package | Version |
|---|---|---|
| C | tree-sitter-c | 0.24.1 |
| Swift | tree-sitter-swift | 0.7.1 |
| Python | tree-sitter-python | 0.25.0 |
| JavaScript | tree-sitter-javascript | 0.25.0 |
| TypeScript, TSX | tree-sitter-typescript | 0.23.2 |
| JSON | tree-sitter-json | 0.24.8 |
| Markdown (block, inline) | @tree-sitter-grammars/tree-sitter-markdown | 0.3.2 |

To update one: replace its `src` directory with the new release's and rerun the Highlight tests.
