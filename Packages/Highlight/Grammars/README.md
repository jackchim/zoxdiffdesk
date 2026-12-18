# Bundled tree-sitter grammars

Generated parsers (`parser.c`) and external scanners, vendored unchanged from each grammar's
published package so builds need no network access and no grammar toolchain. Only `src/parser.c`,
the external scanner (with any file it includes) and `src/tree_sitter/*.h` are kept. Each
directory keeps the grammar's licence; every one is MIT (checked for M3-09, and by
`ci/sbom.py` on every CI run). The highlight queries are in `Sources/Highlight/Queries`. Where
two patterns capture the same node, the later one wins (the convention the bundled queries are
written for); each query's header says where it came from and what was changed.

| Language | Registry | Package | Version |
|---|---|---|---|
| C | npm | tree-sitter-c | 0.24.1 |
| Swift | npm | tree-sitter-swift | 0.7.1 |
| Python | npm | tree-sitter-python | 0.25.0 |
| JavaScript | npm | tree-sitter-javascript | 0.25.0 |
| TypeScript, TSX | npm | tree-sitter-typescript | 0.23.2 |
| JSON | npm | tree-sitter-json | 0.24.8 |
| Markdown (block, inline) | npm | @tree-sitter-grammars/tree-sitter-markdown | 0.3.2 |
| C++ | npm | tree-sitter-cpp | 0.23.4 |
| Rust | npm | tree-sitter-rust | 0.24.0 |
| Go | npm | tree-sitter-go | 0.25.0 |
| Java | npm | tree-sitter-java | 0.23.5 |
| Kotlin | npm | tree-sitter-kotlin | 0.3.8 |
| Shell (Bash) | npm | tree-sitter-bash | 0.25.1 |
| YAML | npm | @tree-sitter-grammars/tree-sitter-yaml | 0.7.1 |
| TOML | npm | @tree-sitter-grammars/tree-sitter-toml | 0.7.0 |
| HTML | npm | tree-sitter-html | 0.23.2 |
| CSS | npm | tree-sitter-css | 0.25.0 |
| SQL | npm | @derekstride/tree-sitter-sql | 0.3.13 |
| Verilog, SystemVerilog | npm | tree-sitter-verilog | 1.0.0 |
| Makefile | npm | tree-sitter-make | 1.1.1 |
| CMake | PyPI | tree-sitter-cmake | 0.7.2.post1 |
| Device Tree | npm | tree-sitter-devicetree | 0.15.0 |

The YAML scanner includes `yaml/src/schema.core.c` (the default YAML 1.2 core schema), so that
file is excluded from compilation in `Package.swift`. CMake is not published on npm; its sources
come from the PyPI source distribution.

One local change: `verilog/src/parser.c` and `cmake/src/scanner.c` include `tree_sitter/*.h`
with angle brackets upstream, which SwiftPM's clang can't resolve; they are switched to quotes,
as every other grammar has them. Redo this after updating either grammar.

To update one: replace its `src` files with the new release's, update this table, run the
Highlight tests and `ci/sbom.py --update`, and review the diff.
