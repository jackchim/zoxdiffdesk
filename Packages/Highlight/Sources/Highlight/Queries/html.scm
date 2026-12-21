; From tree-sitter-html 0.23.2 (queries/highlights.scm), unchanged. Embedded scripts and styles
; stay plain: ZoxDiffDesk runs no injections apart from Markdown's inline grammar.

(tag_name) @tag
(erroneous_end_tag_name) @tag.error
(doctype) @constant
(attribute_name) @attribute
(attribute_value) @string
(comment) @comment

[
  "<"
  ">"
  "</"
  "/>"
] @punctuation.bracket
