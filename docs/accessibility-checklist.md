# Accessibility checklist (M3-06)

Design plan §2 asks that VoiceOver reads line numbers, change types and comments, and that the
app follows the system's Increase Contrast and Reduce Motion settings. Each item says how it is
checked. "CI" items fail the build when they break; "Mac" items need a person on a real Mac
with VoiceOver and are part of the owner's real-Mac pass (M3-13).

| # | Item | How it is checked |
|---|------|-------------------|
| A1 | Every diff row is one VoiceOver element that reads its line number, change type (added, deleted, unchanged) and text, for example "Line 12, added: let a = 1". | CI: `DiffAccessibilityTests` (labels), `testDiffRowsAreReadable` (the label reaches the accessibility tree in the running app) |
| A2 | A split row reads the old half, then the new half; an unchanged line is read once. | CI: `DiffAccessibilityTests` |
| A3 | A row with comment threads under it says how many ("2 comments"). | CI: `DiffAccessibilityTests` |
| A4 | A blank line reads "blank line"; a very long line is cut at 300 characters. | CI: `DiffAccessibilityTests` |
| A5 | A hunk header reads where it starts ("Changes at old line 10, new line 12") and its function context. | CI: `DiffAccessibilityTests`, `testDiffRowsAreReadable` |
| A6 | A commentable row offers "Comment on this line" (split rows: one action per side), which opens the comment editor like a gutter click. | Mac: VoiceOver rotor > Actions on a diff row |
| A7 | Icon-only controls have spoken names: remove path filter, clear search, merge commit, viewed, previous and next result, expand or collapse file, change status, lines added and deleted, show or hide resolved comments, comment actions. Decorative icons are hidden. | Code review of this change; Mac: VoiceOver walk through the sidebar, file headers, find bar and a comment thread |
| A8 | The whole review can be done from the keyboard: commits (J/K), files (] and [), hunks (N/P), viewed (V), approve (⌥A), command palette (⇧⌘P), find (⌘F, Esc). | CI: `testKeyboardReviewFlow` |
| A9 | Increase Contrast switches the diff and syntax colours to the high-contrast palettes, which keep 7:1 for text. | CI: `highContrastPalettes`, `paletteAppearanceFollowsTheSystem`, `syntaxPalette` |
| A10 | Reduce Motion: the app has no animations or transitions of its own, so there is nothing to turn off. | CI-able by search: no `withAnimation`, `.animation(`, `.transition(` or `animator()` in the app's sources (checked 2026-12-18) |
| A11 | Every spoken string is translated into Simplified Chinese. | CI: `ci/check-strings.sh` |
| A12 | With VoiceOver on, moving through a 5,000-line diff stays responsive (labels are built when a row is shown, not for the whole file). | Mac: scroll a large commit with VO-arrow keys |

## Mac walk-through (for M3-13)

1. Turn on VoiceOver (⌘F5), open a repository and a commit with changes in two files.
2. Move into the diff with VO-arrow keys; each row should read as in A1–A5.
3. On an added line, open VO-⌘-Space > Actions and choose "Comment on this line"; the editor opens.
4. Walk the sidebar, a file header, the find bar (⌘F) and a comment thread; no control should
   read only as "button" or as an icon name (A7).
5. Switch to Chinese and repeat step 2; labels read in Chinese.
6. Turn on Increase Contrast in System Settings > Accessibility > Display; colours change (A9).
