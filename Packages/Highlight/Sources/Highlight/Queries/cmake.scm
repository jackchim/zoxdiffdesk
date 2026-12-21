; Written for ZoxDiffDesk against tree-sitter-cmake 0.7.2; later patterns win.

[ "(" ")" ] @punctuation.bracket
[ "$" "{" "}" ] @punctuation.special

(variable) @variable
(normal_command (identifier) @function)

; Arguments: quoted ones are strings, upper-case keywords such as PUBLIC or REQUIRED are constants.
[
  (quoted_argument)
  (bracket_argument)
] @string
((argument (unquoted_argument) @constant)
 (#match? @constant "^[A-Z@][A-Z0-9_]+$"))
(variable_ref) @variable
(escape_sequence) @escape

[
  (function) (endfunction) (macro) (endmacro)
  (if) (elseif) (else) (endif)
  (foreach) (endforeach) (while) (endwhile)
  (block) (endblock)
] @keyword
((normal_command (identifier) @keyword)
 (#match? @keyword "^([cC][oO][nN][tT][iI][nN][uU][eE]|[bB][rR][eE][aA][kK]|[rR][eE][tT][uU][rR][nN])$"))
(function_command (argument_list . (argument) @function))
(macro_command (argument_list . (argument) @function))

[
  (bracket_comment)
  (line_comment)
] @comment
