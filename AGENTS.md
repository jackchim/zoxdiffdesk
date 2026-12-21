# AGENTS.md — rules for anyone (human or agent) changing this repository

## Build and test
- `swift build` / `swift test` — all packages. DiffCore, GitKit, Highlight, ReviewStore and
  RepoWatch also build and test on Linux; DiffUI and AppFeature are macOS only.
- `ci/check-golden.sh` — golden diff corpus (needs git and python3).
- `ci/check-privacy.py` — the privacy manifest (`App/Resources/PrivacyInfo.xcprivacy`) declares
  exactly the required-reason APIs the shipped code calls (M3-12). Calling a new one, such as
  `systemUptime` or a disk-space key, means adding its category and an approved reason there.
- `ci/sbom.py` — after `swift build`, writes the SPDX SBOM and checks that the in-app
  acknowledgements (`Packages/AppFeature/Sources/AppFeature/Resources/Acknowledgements.json`)
  list every SwiftPM package and vendored grammar with its licence text (M3-20). After a
  dependency or grammar change, run `ci/sbom.py --update` and review the diff. Adding a
  third-party component needs the owner's approval first.
- `ci/check-strings.sh` — every `L()` string is in the module's String Catalog
  (`Strings/Localizable.xcstrings`) with an English and a Chinese translation, and the
  generated `Resources/*.lproj/Localizable.strings` match it (M3-08). Edit the catalog, then
  run `ci/check-strings.sh --write`; never edit the `.lproj` tables by hand.
- `ci/build-app.sh` — generates `ZoxDiffDesk.xcodeproj` with XcodeGen and builds the app unsigned.
- `ci/ui-test.sh` — the XCUITest keyboard review flow (M2-19) against the repository
  `ci/ui-fixture.sh` makes; `.github/workflows/ui.yml` runs it on each push and nightly. Keep
  the `accessibilityIdentifier`s it uses (commitList, commitSubject, reviewStatus, viewedCount,
  paletteField, findField, findSummary, layoutPicker, searchField, commentEditor,
  sidePaneDivider) when changing those views.
- `Tools/make-test-repos.sh <dir>` — builds every integration-test repository (M1-21), including
  the malicious one (M1-26); `GitKitTests/MadeReposTests.swift` checks them against git (M1-22).
- `ci/bench-compare.sh` — zdd-bench byte-for-byte comparison on 2000 real commits.
- `Tools/bench-repos.py <dir>` builds the benchmark repositories; `zdd-bench repo` times them;
  `ci/bench-gate.py` compares with the last 7 days (`.github/workflows/bench.yml`, nightly).
  On shared Macs the numbers are indicative only (M2-07, see docs/M2-decisions.md).
- `zdd-bench micro` and the M1-11/M1-12 tests print the measured times. CI only catches
  regressions (fails at twice a target); whether a target is met is judged on the benchmark
  Macs (design plan §8). The M1-11/M1-12 tests and the M2-06 50 MB test run in CI steps of their own
  (`ZDD_TIMINGS=alone` leaves them out of the parallel run).
- `ci/fuzz.sh [seconds]` — libFuzzer on DiffCore (M2-20): 2 minutes per push, 30 minutes
  nightly or with `[fuzz30]` in the commit message. `MutatedPatchTests` is its short form.
- Large files (design plan §6.2): `DiffOptions.deferLargeBodies` makes the parser keep only hunk
  headers and counts past 5,000 changed lines or 2 MB; `FileDiff.loadingDeferredLines()` fills
  in the lines on "load diff". Anything that walks `hunk.lines` must allow for a deferred file.

## Module boundaries (design plan §4.2)
- DiffCore: pure data and parsing. Imports Foundation only. No git, no UI.
- GitKit: the only module that starts processes. Depends on DiffCore for its models.
- Highlight, ReviewStore, RepoWatch: no UI.
- DiffUI: AppKit rendering of DiffCore models. AppFeature: SwiftUI shell, wires everything.
- App/: the app target only (entry point, resources).

## Code rules
- Swift 6 language mode, strict concurrency, `ExistentialAny`. No warnings on macOS CI.
- No force unwraps (`!`) or `try!` in library code.
- Every public declaration has a doc comment.
- Every git invocation goes through `ProcessRunner` and its hardened arguments (§9.2).

## Never
- Edit files under `Tests/Fixtures/golden` by hand, or weaken a test to make it pass.
  Regenerate goldens only with `Tools/golden/make-golden.sh`, and explain why in the PR.
- Disable or skip CI jobs.
- Put credentials, signing identities or tokens in the repository.
- Run a repository's hooks, filters, textconv or external diff drivers from tests or tools
  without the trust decision the design plan requires.

When unsure, stop and ask the owner instead of guessing.
