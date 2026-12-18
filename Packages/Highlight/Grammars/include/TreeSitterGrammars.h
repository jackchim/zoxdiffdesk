// Grammars bundled with ZoxDiffDesk (decision D4): the six MVP languages of M1-07 and the
// languages added for 1.0 in M3-09.
// Sources are vendored unchanged from each grammar's npm release; see Grammars/README.md.
#ifndef ZDD_TREE_SITTER_GRAMMARS_H
#define ZDD_TREE_SITTER_GRAMMARS_H

typedef struct TSLanguage TSLanguage;

const TSLanguage *tree_sitter_c(void);
const TSLanguage *tree_sitter_swift(void);
const TSLanguage *tree_sitter_python(void);
const TSLanguage *tree_sitter_javascript(void);
const TSLanguage *tree_sitter_typescript(void);
const TSLanguage *tree_sitter_tsx(void);
const TSLanguage *tree_sitter_json(void);
const TSLanguage *tree_sitter_markdown(void);
const TSLanguage *tree_sitter_markdown_inline(void);
const TSLanguage *tree_sitter_cpp(void);
const TSLanguage *tree_sitter_rust(void);
const TSLanguage *tree_sitter_go(void);
const TSLanguage *tree_sitter_java(void);
const TSLanguage *tree_sitter_kotlin(void);
const TSLanguage *tree_sitter_bash(void);
const TSLanguage *tree_sitter_yaml(void);
const TSLanguage *tree_sitter_toml(void);
const TSLanguage *tree_sitter_html(void);
const TSLanguage *tree_sitter_css(void);
const TSLanguage *tree_sitter_sql(void);
const TSLanguage *tree_sitter_verilog(void);
const TSLanguage *tree_sitter_make(void);
const TSLanguage *tree_sitter_cmake(void);
const TSLanguage *tree_sitter_devicetree(void);

#endif
