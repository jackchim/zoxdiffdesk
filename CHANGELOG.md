# Changelog

## [v0.0.2] - 2026-12-20
### Added
- The file tree and the list of uncommitted files keep the width you give them, also after a restart.
- UI tests for the keyboard focus, the file tree's width, the first window and one-commit lists.

### Changed
- The smallest window is 1150 points wide, so that no column is cut off; the first one opens at 1440 × 900.
- Esc in the commit search goes back to the commit list.

### Fixed
- ⌥⌘F and Go > Search Commits give the keyboard to the search field on macOS 27.
- J and K work right after launch, without a click in the commit list.
- A new or edited comment's editor has the keyboard; typing no longer triggers the single-key shortcuts.
- The diff follows the window when it gets narrower, and split view fits after a unified diff with a long line.
- File headers, "hidden lines" bars and comments stay in view beside long lines.
- Repositories with one or two commits show whole commit rows.
- "1 comment", "1 file" and "1 hidden line" are singular.
- `ci/ui-test.sh` no longer changes your own copy's preferences, and builds leave no untracked `Info.plist`.

## [v0.0.1]
- Milestones M0 to M2 and part of M3; see `docs/M0-gate.md`, `docs/M2-gate.md` and `docs/M3-decisions.md`.
