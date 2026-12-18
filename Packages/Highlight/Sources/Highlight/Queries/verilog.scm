; Written for ZoxDiffDesk against tree-sitter-verilog 1.0.0; later patterns win.

; Punctuation and operators

[ "(" ")" "[" "]" "{" "}" ] @punctuation.bracket
[ ";" "," "." ":" "#" "@" ] @punctuation.delimiter
[
  "=" "<=" "==" "!=" "===" "!==" "<" ">" ">=" "+" "-" "*" "/" "%" "**" "!" "~" "&" "|"
  "^" "~&" "~|" "~^" "^~" "&&" "||" "<<" ">>" "<<<" ">>>" "?" "->"
] @operator

; Identifiers

(simple_identifier) @variable
(escaped_identifier) @variable
(port_identifier (simple_identifier) @property)
(parameter_identifier (simple_identifier) @constant)
(text_macro_identifier (simple_identifier) @constant)
(module_header (simple_identifier) @type)
(module_instantiation . (simple_identifier) @type)
(instance_identifier (simple_identifier) @variable)
(function_identifier (simple_identifier) @function)
(task_identifier (simple_identifier) @function)
(system_tf_identifier) @function
((simple_identifier) @constant
 (#match? @constant "^[A-Z][A-Z0-9_]+$"))

; Types

[
  (integer_vector_type)
  (integer_atom_type)
  (non_integer_type)
  (net_type)
] @type.builtin

; Literals

[
  (unsigned_number)
  (decimal_number)
  (binary_number)
  (octal_number)
  (hex_number)
  (real_number)
  (fixed_point_number)
  (time_literal)
] @number
(string_literal) @string
(double_quoted_string) @string
(include_compiler_directive_standard) @string

; Keywords

[
  "module" "endmodule" "macromodule" "interface" "endinterface" "package" "endpackage"
  "program" "endprogram" "class" "endclass" "function" "endfunction" "task" "endtask"
  "input" "output" "inout" "ref" "parameter" "localparam" "defparam" "genvar" "generate"
  "endgenerate" "assign" "deassign" "always" "always_comb" "always_ff" "always_latch" "initial"
  "final" "begin" "end" "fork" "join" "join_any" "join_none" "if" "else" "case" "casex" "casez"
  "endcase" "default" "for" "foreach" "forever" "repeat" "while" "do" "break" "continue"
  "return" "wait" "disable" "posedge" "negedge" "edge" "or" "and" "not" "typedef" "struct"
  "union" "enum" "packed" "signed" "unsigned" "import" "export" "extends" "virtual" "static"
  "automatic" "const" "modport" "unique" "priority" "assert" "assume" "cover" "property"
  "endproperty" "sequence" "endsequence" "specify" "endspecify" "primitive" "endprimitive"
  "table" "endtable" "force" "release" "new" "this" "super" "null"
] @keyword
[
  "directive_define" "directive_undef" "directive_include" "directive_ifdef" "directive_ifndef"
  "directive_else" "directive_elsif" "directive_endif" "directive_timescale"
  "directive_default_nettype" "directive_resetall" "directive_line" "directive_celldefine"
  "directive_endcelldefine" "directive_undefineall"
] @keyword

(comment) @comment
