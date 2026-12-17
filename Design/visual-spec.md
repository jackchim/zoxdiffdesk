# Visual spec — draft (M0-08)

Status: **draft, reviewed at M0-09 (2026-12-17)**. High-fidelity designs follow in M1-19.
Source of truth for colours: `Packages/DiffUI/Sources/DiffUI/DiffPalette.swift`.
Specimens: [`specimen-light.svg`](specimen-light.svg), [`specimen-dark.svg`](specimen-dark.svg)
(regenerate with `python3 Tools/design/make-specimens.py`).

## Principles (design plan §7)
GitHub's diff visual language, macOS interaction conventions. Colour is never the only cue:
the gutter also shows `+` / `−`.

## Palette

| Token | Light | Dark | Use |
| --- | --- | --- | --- |
| background | `#FFFFFF` | `#111418` | Text area |
| text | `#1F2328` | `#E3E8EE` | Code |
| secondaryText | `#656D76` | `#8C96A1` | Line numbers, file stats, hunk text |
| gutterBackground | `#F6F8FA` | `#161A1F` | Line-number gutter on context rows |
| additionBackground | `#E6FFEC` | `#2EA043` @ 15% | Added line |
| additionGutter | `#CCF7D6` | `#2EA043` @ 25% | Gutter of an added line (one step darker) |
| additionWord | `#ABF2BC` | `#2EA043` @ 40% | Word-level highlight |
| deletionBackground | `#FFEBE9` | `#F85149` @ 15% | Deleted line |
| deletionGutter | `#FFD6D3` | `#F85149` @ 25% | Gutter of a deleted line |
| deletionWord | `#FFC1C0` | `#F85149` @ 40% | Word-level highlight |
| hunkHeaderBackground | `#DDF4FF` | `#388BFD` @ 15% | `@@ … @@` row |
| fileHeaderBackground | `#F6F8FA` | `#161A1F` | Sticky file header |
| separator | `#D0D7DE` | `#30363D` | Borders between files |
| selection | `#0969DA` @ 20% | `#388BFD` @ 30% | Text selection in the diff |

Translucent dark colours are drawn over `background`. Every line background keeps the text at
a contrast of at least 4.5:1 (checked by `DiffUITests.paletteHex`). An "Increase contrast"
variant is M1-19 work.

## Type
- Code: SF Mono 12 pt (user range 10–18 pt), any monospaced font selectable.
- Line height 1.45× font size, rounded to whole points (12 pt → 17 pt rows).
- Tabs: 4 columns by default (per-repo `.editorconfig` later).
- UI chrome: system font (SF Pro), sizes from the macOS type ramp.

## Gutter
- Unified view: two number columns (old, new), right-aligned, 8 pt trailing padding,
  each sized for the widest number in the file (minimum 3 digits), then a sign column (`+`, `−`).
- Split view: one number column per side; the empty side of an unmatched row uses
  `gutterBackground` across the whole half.
- Hover shows the "add comment" button in the gutter (M1).

## Hunk header
- Full-width row in `hunkHeaderBackground`, text in `secondaryText`:
  `@@ -12,7 +12,8 @@` followed by git's function context.
- Clicking it expands context (M2). It stays one row high; long function context is truncated
  with an ellipsis, never wrapped.

## File header
- Sticky while its file is on screen: path, rename arrow (`old → new`), mode change, `+N −M`,
  "Viewed" checkbox on the right (M1).

## Provisional defaults (owner did not choose at M0-09)
These were open questions at the M0-09 gate. The owner confirmed D1–D6 without answering them,
so the draft uses the defaults below until M1-19 (high-fidelity design review) settles them.

1. **Dark background: fixed `#111418`** (provisional). A fixed colour keeps every line
   background's contrast checkable in tests; the system window background varies with the
   desktop tint and "Increase contrast". Revisit in M1-19.
2. **`+` / `−` sign column in both unified and split view** (provisional). Colour must never
   be the only cue (§7 principles), and split view otherwise relies on colour alone.
   Revisit in M1-19.
