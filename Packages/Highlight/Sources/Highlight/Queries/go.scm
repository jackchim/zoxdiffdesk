; Adapted from tree-sitter-go 0.25.0 (queries/highlights.scm), reordered so later patterns
; win, as ZoxDiffDesk expects.

; Identifiers

(identifier) @variable
(field_identifier) @property
(type_identifier) @type
(package_identifier) @variable

; Punctuation and operators

[ "(" ")" "[" "]" "{" "}" ] @punctuation.bracket
[ "." "," ";" ":" ] @punctuation.delimiter
[
  "--" "-" "-=" ":=" "!" "!=" "..." "*" "*=" "/" "/=" "&" "&&" "&=" "%" "%=" "^" "^="
  "+" "++" "+=" "<-" "<" "<<" "<<=" "<=" "=" "==" ">" ">=" ">>" ">>=" "|" "|=" "||" "~"
] @operator

; Functions

(call_expression
  function: (identifier) @function)
(call_expression
  function: (identifier) @function.builtin
  (#match? @function.builtin "^(append|cap|clear|close|complex|copy|delete|imag|len|make|max|min|new|panic|print|println|real|recover)$"))
(call_expression
  function: (selector_expression
    field: (field_identifier) @function.method))
(function_declaration
  name: (identifier) @function)
(method_declaration
  name: (field_identifier) @function.method)

; Literals

[
  (interpreted_string_literal)
  (raw_string_literal)
  (rune_literal)
] @string
(escape_sequence) @escape
[
  (int_literal)
  (float_literal)
  (imaginary_literal)
] @number
[
  (true)
  (false)
  (nil)
  (iota)
] @constant.builtin

; Keywords

[
  "break" "case" "chan" "const" "continue" "default" "defer" "else" "fallthrough" "for" "func"
  "go" "goto" "if" "import" "interface" "map" "package" "range" "return" "select" "struct"
  "switch" "type" "var"
] @keyword

(comment) @comment
