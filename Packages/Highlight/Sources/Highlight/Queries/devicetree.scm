; Adapted from tree-sitter-devicetree 0.15.0 (queries/highlights.scm): the catch-all
; identifier pattern moved first and literals added, since ZoxDiffDesk lets later patterns win.

(identifier) @variable

[
    "/delete-node/"
    "/delete-property/"
    "/dts-v1/"
    "/incbin/"
    "/include/"
    "/memreserve/"
    "/omit-if-no-ref/"
    "#define"
    "#undef"
    "#include"
    "#if"
    "#elif"
    "#else"
    "#endif"
    "#ifdef"
    "#ifndef"
] @keyword

[
    "!"
    "~"
    "-"
    "+"
    "*"
    "/"
    "%"
    "||"
    "&&"
    "|"
    "^"
    "&"
    "=="
    "!="
    ">"
    ">="
    "<="
    ">"
    "<<"
    ">>"
] @operator

[
    ","
    ";"
] @punctuation.delimiter

[
    "("
    ")"
    "{"
    "}"
    "<"
    ">"
] @punctuation.bracket

(call_expression
    function: (identifier) @function)

(node
    name: (identifier) @tag)

(node
    label: (identifier) @label)

(property
    label: (identifier) @label)

(memory_reservation
    label: (identifier) @label)

(property
    name: (identifier) @property)


(unit_address) @tag

(reference) @constant

(comment) @comment
(string_literal) @string
(system_lib_string) @string
(byte_string_literal) @string
(escape_sequence) @escape
(integer_literal) @number
(preproc_def name: (identifier) @constant)
(preproc_function_def name: (identifier) @function)
"/plugin/" @keyword
"=" @operator
((identifier) @constant
 (#match? @constant "^[A-Z][A-Z0-9_]+$"))
(reference (identifier) @constant)
