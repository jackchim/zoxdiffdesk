// Grammars bundled with ZoxDiffDesk (decision D4; the six MVP languages of M1-07).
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

#endif
