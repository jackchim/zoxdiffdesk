# M2 review decisions

On 2026-12-17 the owner wrote: "在完成所有阶段任务前，由你来做评审决策。" Until every phase
is finished, Claude decides the design, code and contract review points itself and records
each decision here with its reasons. These stay with the owner: tests on a real Mac (M1 Air
scrolling and frame rate, the trust prompt by hand), signing and notarisation, final hands-on
acceptance, the benchmark Mac for M2-07 and M2-26, and anything that can't be undone or that
reaches outside the repository (settings, visibility, licences in a release, anything public).

## M2-17 word wrap
Recorded in `Design/hifi/README.md` ("Word wrap — decided by Claude"): wrap by character,
CJK and emoji count as two columns, row heights come from column counts.

## M2-19 keyboard review flow (XCUITest)
Decided by Claude, 2026-12-17.

- **What the test covers.** One commit reviewed by keyboard alone, in the real app: J/K
  between commits, V marks a file viewed (the "n/m viewed" count is checked), ] and N move on,
  ⌥A approves (the status menu is checked), ⇧⌘P runs "Split View" from the command palette
  (the layout picker is checked), ⌘F finds "zebra" ("1 of 2" is checked) and Esc gives the keys
  back to the review. These are the steps US-05 and §7.8 promise; mouse-only paths stay with
  the unit tests in `KeyboardTests`.
- **Fixture.** `ci/ui-fixture.sh` makes a three-commit repository with fixed dates, so the
  list order and the counts never change. A real repository would make the test depend on
  history it doesn't own.
- **How the app is pointed at it.** Two launch arguments, `-ZDDOpenRepository` and
  `-ZDDDataDirectory`, read from the UserDefaults argument domain (`LaunchOption`). Chosen over
  a separate test build configuration because the test then drives the same build users get.
  Both are harmless if someone passes them by hand: one opens a folder through the normal
  checks (the trust prompt still applies), the other moves review data elsewhere.
- **Where it runs.** Its own workflow, `.github/workflows/ui.yml`, on every push to a work
  branch, nightly at 11:37 UTC and by hand. Kept out of `ci.yml` so the main macOS job doesn't
  grow, and so a UI-only failure is easy to tell apart.
- **No automatic retries.** A flaky UI test would be hidden by a retry. The WBS asks for the
  nightly run to pass steadily, so failures stay visible and get fixed.
- **Identifiers.** Accessibility identifiers are fixed English names, not localised text, so
  the test doesn't break when wording or language changes. The status menu and layout picker
  also carry an accessibility value with their current choice, which helps VoiceOver too.
