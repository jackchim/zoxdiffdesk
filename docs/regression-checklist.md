# Regression checklist: macOS 15, 26 and the newest release (M3-14)

The WBS acceptance is "回归清单全部通过". The `macOS regression` workflow
(`.github/workflows/regress.yml`) runs on every push, nightly and on demand, in three legs:

| Leg | Runner | Toolchain | What runs | Why |
|-----|--------|-----------|-----------|-----|
| R-15 | macos-15 | Xcode 16.4, warnings are errors | everything: unit and timing tests, app build, UI tests | The lowest macOS we support, built with the toolchain we ship with. |
| R-26 | macos-26 | the app and UI tests built by R-15 | UI tests, without rebuilding | The newest macOS release (26, as of December 2026) running what we ship. The macOS 26 runner image has no Xcode 16.4, so R-15's build is carried over. |
| R-26n | macos-26 | newest non-beta Xcode, warnings reported | everything, rebuilt | Early warning: the next Xcode we will move to still builds and passes. |

When a newer macOS ships, add a leg for its runner label and move "newest release" to it. A leg
fails when its Xcode is missing (`ci/select-xcode.sh`), so no leg passes on the wrong toolchain.
On R-26, R1 and R2 are covered by R-26n (rebuilt with the newer Xcode), not by the shipping
build; the shipping build's unit tests on macOS 26 are part of the owner's real-Mac pass.

Each automated item below must pass on every leg that runs it. "Mac" items need a person on a real Mac of
that version and are part of the owner's real-Mac pass (with M3-13 and M3-15).

| # | Item | How it is checked |
|---|------|-------------------|
| R1 | Every unit, golden, fuzz-seed and integration test passes (DiffCore, GitKit, ReviewStore, RepoWatch, Diagnostics, Highlight, DiffUI, AppFeature). | CI: `swift test` |
| R2 | The app builds unsigned and its privacy manifest matches the code. | CI: `ci/build-app.sh` |
| R3 | The keyboard review flow works end to end: open, J/K, ] [, N/P, V, comment, approve, palette, find. | CI: `testKeyboardReviewFlow` |
| R4 | Diff rows are read by VoiceOver with line numbers and change types. | CI: `testDiffRowsAreReadable` |
| R5 | The main window draws in light and dark, unified and split; screenshots are kept per leg for comparison. | CI: `ScreenshotUITests`, artifact `regress-<runner>-xcode-<version>` |
| R6 | The runner's git is found and run in safe mode: repository hooks and config commands never run. | CI: GitKit `HardeningTests` on each leg |
| R7 | File watching picks up a commit made in the terminal. | CI: `testACommitInTheTerminalIsListedQuickly` (inside `swift test`) |
| R8 | Memory pressure empties the caches without breaking the review. | CI: `MemoryPressureTests` |
| R9 | Increase Contrast and the system appearance switch the palettes. | CI: palette tests; Mac: toggle both in System Settings with a commit open |
| R10 | First launch on a clean account: Gatekeeper, the repository trust prompt, the data folder. | Mac (with M3-15; needs the signed build) |
| R11 | Liquid Glass on macOS 26: toolbar, sidebar and sheets look right and text stays readable. | Mac: compare with the R-26 screenshots |
| R12 | Upgrade from the previous build keeps reviews and settings (database migrations). | CI: ReviewStore migration tests; Mac: with Sparkle (M3-02) |
| R13 | The keyboard goes where it is needed: the commit list at launch, the search field with ⌥⌘F, a new comment's editor. The file tree keeps its width between commits, no column is cut off in the first window, and a one-commit list shows whole rows. | CI: `KeyboardFocusUITests`; found on macOS 27.2, which no CI leg runs yet |

## Owner's pass on a real Mac

1. On each of macOS 15 and 26, install the build from the release candidate.
2. Walk R9–R12 above.
3. Open a large repository you know and review one commit by keyboard only.
4. Note any difference from the R-15 / R-26 screenshots.
