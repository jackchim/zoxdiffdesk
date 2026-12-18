; Written for ZoxDiffDesk against tree-sitter-kotlin 0.3.8 (fwcd); later patterns win.

; Punctuation and operators

[ "(" ")" "[" "]" "{" "}" ] @punctuation.bracket
[ "." "," ";" ":" "::" "?." ] @punctuation.delimiter
[
  "!" "!!" "!=" "!==" "%" "%=" "&&" "*" "*=" "+" "++" "+=" "-" "--" "-=" "->" ".." "/" "/="
  "<" "<=" "=" "==" "===" ">" ">=" "?:" "||" "@"
] @operator

; Identifiers

(simple_identifier) @variable
(type_identifier) @type
(class_parameter (simple_identifier) @property)
(navigation_suffix (simple_identifier) @property)
(enum_entry (simple_identifier) @constant)
((simple_identifier) @constant
 (#match? @constant "^[A-Z][A-Z0-9_]+$"))
(this_expression) @variable.builtin
(super_expression) @variable.builtin
(label) @label

; Functions

(function_declaration (simple_identifier) @function)
(call_expression (simple_identifier) @function)
(call_expression
  (navigation_expression
    (navigation_suffix
      (simple_identifier) @function)))
(constructor_invocation (user_type (type_identifier) @type))
(annotation (user_type (type_identifier) @attribute))
(annotation "@" @attribute)

; Literals

(string_literal) @string
(character_literal) @string
(character_escape_seq) @escape
(interpolated_identifier) @variable
[ "$" "${" ] @punctuation.special
[
  (integer_literal)
  (long_literal)
  (hex_literal)
  (bin_literal)
  (unsigned_literal)
  (real_literal)
] @number
(boolean_literal) @constant.builtin
"null" @constant.builtin

; Keywords

[
  (class_modifier)
  (member_modifier)
  (function_modifier)
  (property_modifier)
  (platform_modifier)
  (variance_modifier)
  (parameter_modifier)
  (visibility_modifier)
  (reification_modifier)
  (inheritance_modifier)
] @keyword
[
  "val" "var" "fun" "class" "interface" "object" "companion" "enum" "typealias" "constructor"
  "init" "package" "import" "if" "else" "when" "for" "while" "do" "try" "catch" "finally"
  "in" "!in" "is" "!is" "as" "as?" "by" "where" "get" "set" "return" "return@" "throw" "break"
  "break@" "continue" "continue@"
] @keyword

; Comments

[
  (line_comment)
  (multiline_comment)
  (shebang_line)
] @comment
