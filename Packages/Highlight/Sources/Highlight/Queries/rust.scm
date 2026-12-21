; Adapted from tree-sitter-rust 0.24.0 (queries/highlights.scm), reordered so later patterns
; win, as ZoxDiffDesk expects; numbers are @number like the other bundled languages.

; Punctuation and operators

[ "(" ")" "[" "]" "{" "}" ] @punctuation.bracket
[ "::" ":" "." "," ";" ] @punctuation.delimiter
[ "*" "&" "'" ] @operator
[
  "=" "==" "!=" "<" "<=" ">" ">=" "+" "+=" "-" "-=" "/" "/=" "%" "%=" "!"
  "&&" "||" "|" "^" "<<" ">>" "->" "=>" ".." "..=" "?"
] @operator

(type_arguments [ "<" ">" ] @punctuation.bracket)
(type_parameters [ "<" ">" ] @punctuation.bracket)

; Identifiers

(identifier) @variable
(field_identifier) @property
(type_identifier) @type
(primitive_type) @type.builtin
(shorthand_field_identifier) @property

; Uppercase names in paths are types; uppercase names are enum constructors.
((identifier) @constructor
 (#match? @constructor "^[A-Z]"))
((scoped_identifier
  path: (identifier) @type)
 (#match? @type "^[A-Z]"))
((scoped_type_identifier
  path: (identifier) @type)
 (#match? @type "^[A-Z]"))
(struct_pattern
  type: (scoped_type_identifier
    name: (type_identifier) @constructor))
; All-caps names are constants.
((identifier) @constant
 (#match? @constant "^[A-Z][A-Z\\d_]+$"))

(parameter (identifier) @variable.parameter)
(lifetime (identifier) @label)
(self) @variable.builtin

; Functions

(call_expression
  function: (identifier) @function)
(call_expression
  function: (field_expression
    field: (field_identifier) @function.method))
(call_expression
  function: (scoped_identifier
    "::"
    name: (identifier) @function))
(generic_function
  function: (identifier) @function)
(generic_function
  function: (scoped_identifier
    name: (identifier) @function))
(generic_function
  function: (field_expression
    field: (field_identifier) @function.method))
(macro_invocation
  macro: (identifier) @function.macro
  "!" @function.macro)
(function_item (identifier) @function)
(function_signature_item (identifier) @function)

; Literals

(char_literal) @string
(string_literal) @string
(raw_string_literal) @string
(escape_sequence) @escape
(boolean_literal) @constant.builtin
(integer_literal) @number
(float_literal) @number

; Keywords

[
  "as" "async" "await" "break" "const" "continue" "default" "dyn" "else" "enum" "extern" "fn"
  "for" "gen" "if" "impl" "in" "let" "loop" "macro_rules!" "match" "mod" "move" "pub" "raw"
  "ref" "return" "static" "struct" "trait" "type" "union" "unsafe" "use" "where" "while" "yield"
] @keyword
(crate) @keyword
(mutable_specifier) @keyword
(super) @keyword
(use_list (self) @keyword)
(scoped_use_list (self) @keyword)
(scoped_identifier (self) @keyword)

; Attributes and comments

(attribute_item) @attribute
(inner_attribute_item) @attribute
(attribute (identifier) @attribute)
(attribute (scoped_identifier name: (identifier) @attribute))
(line_comment) @comment
(block_comment) @comment
