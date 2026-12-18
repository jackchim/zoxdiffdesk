# M3 review decisions

The owner's rule from M2 still holds (2026-12-17: "在完成所有阶段任务前，由你来做评审决策。").
Claude decides design, code and contract review points and records each one here with its
reasons. On 2026-12-18 the owner put the real-Mac checks, signing and notarisation, Beta
recruitment and the M2 gate approval aside for later ("后续再处理") and asked for the remaining
work to go on. Still with the owner: tests on a real Mac, signing and notarisation, final
acceptance, the benchmark Mac, adding third-party code or licences to a release, and anything
that can't be undone or reaches outside the repository.

## M3-10 memory pressure and cache budgets
Decided by Claude, 2026-12-18. Acceptance (WBS): "模拟内存压力时缓存清空且不崩溃".

- **Budgets by bytes, not entries.** Design plan §8 asks for an LRU of parsed diffs with a
  256 MB default, counted per file. `ByteBudgetCache` (DiffCore) is that LRU: each entry
  carries an estimated cost, the oldest entries go first, and an entry bigger than the whole
  budget is not kept. `FileDiff.estimatedBytes` counts the patch bytes plus the line, hunk and
  header records; it errs low on small files and is close on big ones, which are the ones that
  matter.
- **Parsed diffs.** Each window's `RepositoryModel` keeps a `ParsedDiffCache` (256 MB) keyed by
  repository identity and path, both sides of the diff and the diff options. Commits never
  change, so going back to a commit shows it without asking git (`diffCalls` stays 0). A diff
  read file by file after a damaged object is not cached, so the damage is reported again.
  The cache belongs to the model rather than the process so that tests, which build many
  models over repositories with identical commit names, never see each other's diffs.
- **Highlight results.** The highlighter keeps its 256-entry cap and gains a 64 MB byte budget,
  since one large file's spans can be tens of megabytes. Parsers and compiled queries are not
  purged: they are small and slow to rebuild.
- **Laid-out text.** The diff table's Core Text cache, wrap measurements and thread heights are
  dropped when `DiffTableView.purgeCachesNotification` is posted. Lines are laid out again as
  they are drawn; row heights come out the same, so nothing jumps.
- **Pressure events.** `MemoryPressureMonitor` (Diagnostics) listens to
  `DispatchSource.makeMemoryPressureSource` for warning and critical events and runs every
  registered purge handler; the app installs one handler at launch (`AppCaches.install()`).
  Warning and critical do the same thing: every cache here is only for speed, so there is
  nothing gained by keeping part of it. The review on screen keeps its own files and stays
  usable.
- **How it's tested.** `simulate(_:)` runs the same path as a system event. Linux tests cover
  the cache, the monitor and the highlighter purge; a macOS test opens a repository, fills the
  caches, simulates a critical event and checks that the caches are empty, the review on
  screen still has its rows and the next commit loads from git.
- **Rejected.** A global parsed-diff cache shared by every window (simpler, but tests and
  windows would share state), and a purge that also drops the current review's highlight and
  word-emphasis results (the view would flicker back to plain text while memory is tight,
  which is when redrawing costs the most).

## M3-12 privacy manifest and crash report switch
Decided by Claude, 2026-12-18. Acceptance (WBS): "隐私报告无缺项".

- **What the manifest says.** `App/Resources/PrivacyInfo.xcprivacy`: no tracking, no tracking
  domains, no collected data types (the app sends nothing; a diagnostic report leaves the Mac
  only when the user sends it). Required-reason APIs, from a scan of the shipped code:
  file timestamps (`attributesOfItem` in GitKit and the log file, modification dates of
  backups) with C617.1 (the app's own container), 3B52.1 (files in a repository the user
  opened) and DDA9.1 (backup dates shown in Settings > Data); `UserDefaults` with CA92.1.
  The design plan also named disk space, but no code checks free space, so it is not
  declared; declaring an unused category would make the report wrong the other way.
- **How "无缺项" is checked.** Xcode's privacy report needs an archive opened in Organizer,
  which CI can't do. `ci/check-privacy.py` does the part that drifts: it scans the shipped
  Swift and C sources for Apple's required-reason APIs and fails when a used category is not
  declared, when a declared one is unused, when a reason is not one Apple allows for its
  category, or when tracking or collected data appear. The golden job runs it on every push,
  and the macOS app build checks that the built bundle carries a manifest that parses. Third
  party packages (GRDB, tree-sitter) ship their own manifests where they need one; Xcode merges
  those into the report. The owner's Organizer report at release time (M3-19) stays the final
  word.
- **Crash report switch.** Settings > Privacy has "Offer a diagnostic report after a crash",
  off by default (§9). MetricKit crash diagnostics are saved as `crash-*.json`. On launch, and
  when MetricKit delivers a crash, the app looks for a crash newer than the last one handled:
  - switch on: it offers to make a diagnostic report (§10b); the report sheet lists the files
    and the user decides whether to send them;
  - switch off and never asked: it asks once whether to turn the switch on and make a report
    ("首次崩溃后询问用户"); "Not Now" is remembered and not asked again;
  - otherwise nothing.
  Nothing is sent in any case; the app has no upload path.
- **Rejected.** A "did the last run exit cleanly" flag as the crash signal: force quits,
  power loss and Xcode's stop button would all look like crashes. MetricKit reports real
  crashes only. The cost is that MetricKit may deliver a crash a little after launch rather
  than at it, which is why the app also checks when a crash arrives.
- **Update check.** Stays disabled ("This build has no update check") until Sparkle (M3-02),
  which needs the owner's signing setup.

## M3-06 VoiceOver and keyboard accessibility
Decided by Claude, 2026-12-18. Acceptance (WBS): "可访问性检查清单通过". The checklist is
`docs/accessibility-checklist.md`; its CI items pass when the build is green, and its Mac items
join the owner's real-Mac pass (M3-13).

- **Rows speak through their views.** The diff is an `NSTableView` whose rows draw text with
  Core Text, so VoiceOver saw empty rows. Each `LineRowView` now reports itself as one static
  text element whose label is built in `DiffAccessibility` when the row is shown. Building
  labels lazily keeps a 5,000-line file as fast as before; nothing is computed for rows that
  are not on screen.
- **What a row says.** Line number first, then the change type, then the text, then the
  comment count ("Line 12, added: let a = 1, 2 comments"). A deleted line uses its old number
  and every other line its new number, matching the gutter. A split row reads old then new and
  reads an unchanged line once. Text is cut at 300 characters so one minified line does not
  hold VoiceOver for minutes.
- **Commenting without the mouse.** The gutter click is the only way to start a comment, so
  each commentable row offers a custom action that calls the same handler. Rejected: a hidden
  button per row, which would add a tab stop to every line.
- **Icon buttons.** SwiftUI reads an SF Symbol by its symbol name. Every icon-only control got
  an explicit label, and icons that only decorate a label next to them are hidden.
- **Contrast and motion.** Increase Contrast was already handled in M2 (high-contrast
  palettes). The app has no animations of its own, so Reduce Motion needs no switch; any
  animation added later must check `accessibilityReduceMotion`.
- **Tests.** `DiffAccessibilityTests` checks the labels; the UI test `testDiffRowsAreReadable`
  checks that a row's label reaches the accessibility tree of the running app.
