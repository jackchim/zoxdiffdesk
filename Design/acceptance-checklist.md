# Design acceptance checklist (M3-07)

The high-priority list the plan allows for M3-07 (§13 buffers, item 5), taken from
[`visual-spec.md`](visual-spec.md) and the approved hi-fi mockups in [`hifi/`](hifi/).
"CI" items are checked on every push; "Shot" items are compared by eye against the mockups
using the screenshots the UI workflow uploads (artifact `screenshots`: main window, light and
dark, unified and split); "Mac" items need a real Mac and belong to the owner's visual check
(M3-16).

| # | Item | Check | Status |
|---|------|-------|--------|
| V1 | Palette tokens are the spec's values in light, dark and both high-contrast palettes | CI: `paletteHex`, `highContrastPalettes`, `ci/check-design.sh` (specimens and mockups regenerate unchanged) | passes |
| V2 | Code text keeps 4.5:1 on every line background (7:1 with Increase Contrast); find highlights keep 4.5:1 | CI: `paletteHex`, `highContrastPalettes`, `findHighlightsKeepContrast` | passes |
| V3 | Colour is never the only cue: `+` / `−` column in unified and split view | CI: `typeAndGutterMatchTheSpec`; Shot | passes in code |
| V4 | Code in SF Mono 12 pt, rows 17 pt (1.45×), tabs 4 columns | CI: `typeAndGutterMatchTheSpec`, `diffFontFamily` | passes |
| V5 | Line numbers right-aligned, at least 3 digits wide, 8 pt padding | CI: `typeAndGutterMatchTheSpec`; Shot | passes in code |
| V6 | Split view: the empty half of an unmatched row is `gutterBackground` | Code (`emptyFill`); Shot | passes in code |
| V7 | Hunk header: full width, `hunkHeaderBackground`, text in `secondaryText`, one row high, long context ends in "…" | CI: `typeAndGutterMatchTheSpec`, `longHeadersAreCutWithAnEllipsis`; Shot | fixed in M3-07 (was drawn past the edge) |
| V8 | File header stays at the top while its file is on screen; N/P and ] [ land below it, not under it | Code (floating group rows); Mac: scroll a two-file commit | fixed in M3-07 (was not sticky) |
| V9 | File header: path, rename arrow, mode change, `+N −M`, Viewed checkbox on the right | Code; Shot | passes in code |
| V10 | Light, dark and Increase Contrast follow the system live | CI: `paletteAppearanceFollowsTheSystem` | passes |
| V11 | Main window matches `hifi/main-unified-*.svg` and `hifi/main-split-*.svg` | Shot (owner, M3-16) | screenshots produced each push |
| V12 | Command palette, find bar, settings, empty states and trust alert match their mockups | Mac (owner, M3-16) | open |
| V13 | App icon in every size | Owner (M3-16, "图标各尺寸导出") | open |
