; From tree-sitter-json 0.24.8, with the key pattern moved last: ZoxDiffDesk lets later
; patterns win, as the other bundled queries expect.

(string) @string

(number) @number

[
  (null)
  (true)
  (false)
] @constant.builtin

(escape_sequence) @escape

(comment) @comment

(pair
  key: (_) @string.special.key)
