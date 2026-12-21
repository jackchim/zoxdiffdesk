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

## M3-08 String Catalog for English and Chinese
Decided by Claude, 2026-12-18. Acceptance (WBS): "无未翻译字符串".

- **Catalog, not .strings.** The design plan (§2) puts all strings in a String Catalog. DiffUI
  and AppFeature each now keep one `Strings/Localizable.xcstrings` with English and
  Simplified Chinese, converted one to one from the old `.strings` tables.
  Keys stay the English text, so `L()` and every call site are unchanged. Entries are marked
  `extractionState: manual` because `L()` is our own function and Xcode's extractor does not
  see it; without the mark Xcode would flag every entry as stale.
- **What "untranslated" means and how it is checked.** `ci/check-strings.sh` now reads the
  catalogs and fails when a key used in code is missing or unused, when an English or Chinese
  value is missing or not in the `translated` state, when a Chinese value has no Chinese
  characters (an English string left behind) unless the key is a name kept as is (Git,
  Homebrew, Base, Head), or when the Chinese format specifiers differ from the key's, which
  would garble or crash `String(format:)`. Positional specifiers (`%1$d`) count as the same
  argument.
- **What ships (revised after CI).** `swift build` copies a catalog into the bundle without
  compiling it, so the first CI run found only English in the bundle. The catalog stays the
  one file to edit, and is excluded from the SwiftPM target; `ci/check-strings.sh --write`
  generates `Resources/en.lproj` and `Resources/zh-Hans.lproj/Localizable.strings` from it,
  and the check fails when the committed tables differ from the catalog. SwiftPM and Xcode
  build both handle plain `.strings`, so the command line and the app ship the same text.
  Rejected: a build-tool plugin that compiles the catalog (`xcstringstool` exists only with
  Xcode, so Linux builds would differ) and relying on Xcode's catalog support alone (tests run
  under `swift test`).
- **The build is checked too.** `StringCatalogTests` in DiffUI and AppFeature read the compiled
  Chinese table out of each module bundle, so a catalog that SwiftPM or Xcode failed to
  compile shows up as a failing test, not as an English app on a Chinese Mac.
- **Wording.** While converting, the line labels added for VoiceOver in M3-06 were reworded
  from "旧第 n 行" to "旧版第 n 行", which reads naturally.
- **Plurals.** English has a few "%d files"-style strings that read "1 files". A catalog can
  hold plural variants, but `L()` formats with `String(format:)`, and switching the affected
  strings to plural variants is a separate change best checked on a real Mac. Left for
  M3-13's localisation pass; Chinese needs no plural forms.
- **System menus.** `CFBundleLocalizations` already lists en and zh-Hans, so macOS shows its
  own menu items (Edit, Window, Quit) in Chinese on a Chinese Mac.

## M3-17 user docs and in-app help
Decided by Claude, 2026-12-18. Acceptance (WBS): "快捷键页与入门指南完成".

- **In the app.** The Help menu now has Getting Started and Keyboard Shortcuts (⌘/, as design
  plan §7 asks: "帮助 → 快捷键"), above Generate Diagnostic Report. Both open as sheets, so
  single-letter review keys stay off while they are up. The empty window links to Getting
  Started next to Open Repository. The system's default "ZoxDiffDesk Help" item is replaced,
  because the app ships no Help Book and the item would only say help is unavailable.
- **One list of shortcuts.** The shortcuts page is built from the command palette's list, so
  titles and keys are the menus' own and translate with them. The few shortcuts that are not
  palette commands (⇧⌘P, ⌘G, ⇧⌘G, Esc, ⌘/, ⌘,) are added by `ShortcutGuide`. `HelpTests`
  fails if a palette shortcut or one of ReviewKeys' single keys is missing from the page.
- **Outside the app.** `docs/user/` has the getting-started guide and the shortcut table in
  English and Chinese, for the README, the release page and Beta testers. They say the same
  as the in-app pages; the trust prompt and privacy notes there come from M1-25 and M3-12.
- **Rejected.** An Apple Help Book: it needs its own bundle format, indexing and a signed
  build to test, for two short pages. A web page: the app would have to open a link, and the
  docs would drift from the build the user has.

## M3-20 licences, SBOM and acknowledgements
Decided by Claude, 2026-12-18. Acceptance (WBS): "CI 产出 SBOM，致谢页列出全部依赖及许可证".

- **What ships.** Three SwiftPM packages (GRDB.swift, MIT; SwiftTreeSitter, BSD-3-Clause;
  tree-sitter, MIT) and the tree-sitter grammars vendored in `Packages/Highlight/Grammars`
  (seven when this was decided, 22 after M3-09; all MIT). GRDB uses the SQLite that comes with macOS, so no SQLite code ships. The
  highlight queries come from the grammar packages and fall under their licences.
- **SBOM.** `ci/sbom.py` writes an SPDX 2.3 JSON file from `Package.resolved` and the grammar
  table, with each component's exact version, source, purl and licence. The Linux CI job runs
  it after the build and uploads `sbom.spdx.json` as an artifact. SPDX was chosen over
  CycloneDX because it is the format Apple's and GitHub's tooling read; either would meet
  the criterion.
- **Acknowledgements page.** Help > Acknowledgements lists every component with its licence
  name, website and full licence text (MIT and BSD require the text to ship with the app).
  The list is `Resources/Acknowledgements.json` in AppFeature, written by
  `ci/sbom.py --update` from the real checkouts and committed, so the reviewer sees licence
  changes in the diff.
- **What fails CI.** A shipped component missing from the page, an acknowledged one no longer
  shipped, a licence text that differs from the checked-out one (for example a dependency
  update that changed it), a licence the script can't identify, or one outside the accepted
  permissive set (MIT, BSD-2/3-Clause, Apache-2.0, ISC, Zlib). A copyleft dependency would
  stop the build until the owner decides.
- **Not done here.** The app's own licence (the repository has none) and whether the release
  notes repeat the list are the owner's call, with the release (M3-11).

## M3-07 visual polish against the design
Decided by Claude, 2026-12-18. Acceptance (WBS): "设计验收清单全部通过".

- **Scope.** The plan's buffer list allows M3-07 to shrink to a high-priority checklist, and
  the visual sign-off itself is the owner's (M3-16). The checklist is
  `Design/acceptance-checklist.md`: thirteen items from the visual spec and the approved
  mockups, each with how it is checked. Every item that code and CI can decide passes; V11–V13
  wait for the owner's eye on a Mac.
- **Two gaps found and fixed.** (1) Hunk headers drew long function context past the row's
  edge; they now end in "…" at the row's width (`LineText.fitting`). (2) File headers were
  not sticky, though the spec says they are; they are now NSTableView group rows with
  `floatsGroupRows`, so the current file's header stays on top. Scrolling to a hunk or a line
  now stops one header-height lower so the target is not hidden under it, and the "row being
  read" (which N, P and V use) is taken just below the header.
- **Screenshots for the owner.** A UI test (`ScreenshotUITests`) opens the fixture repository
  in light and dark, unified and split, and the UI workflow uploads the four pictures as the
  `screenshots` artifact on every push, so M3-16 can compare them with `Design/hifi` without
  building the app.
- **Rejected.** Pixel-diffing the screenshots against the SVG mockups: the mockups are
  drawn, not rendered by AppKit, so every font and anti-aliasing difference would fail it.

## M3-14 regression on macOS 15, 26 and the newest release
Decided by Claude, 2026-12-18. Acceptance (WBS): "回归清单全部通过".

- **What is done now.** The WBS puts M3-14 after the Beta fixes (M3-03, M3-04), which wait on
  the Beta. The machinery does not: the `macOS regression` workflow runs the full test suite,
  the app build and the UI tests on macOS 15 with Xcode 16.4; runs that same build's UI tests
  on macOS 26; and rebuilds and runs everything on macOS 26 with the newest Xcode as an early
  warning. The checklist is `docs/regression-checklist.md`.
- **Why the build is carried over.** The first run showed the macOS 26 runner image has only
  Xcode 26.x, so "macOS 26 with Xcode 16.4" cannot be built there. The UI tests are built
  once on macOS 15 (`ci/ui-test.sh build`), packed with tar so signatures and executable bits
  survive, and run on macOS 26 with `xcodebuild test-without-building`. That is the closest CI
  gets to the shipped app on macOS 26.
  The final pass is run again on the release candidate (M3-19).
- **Newest release.** macOS 26 is the newest release as of December 2026, so "26" and "newest
  release" are one runner today. The checklist says to add a leg when a newer macOS ships.
- **Timing tests run alone.** The first run also measured 245 ms for the 100 000-commit filter
  (fails past 200 ms) on macOS 26 while other suites ran beside it; like the other timing
  tests, it now runs in a step of its own in both workflows. Its threshold is unchanged. The
  5 000-line highlight guard (fails past 5 s) later took 22 s there beside other suites and
  1.6 s alone, and got the same treatment.
- **First finding on macOS 26.** The command palette opened but its field did not get the
  keyboard (both the 16.4 build and the newest Xcode's build; macOS 15 was fine): macOS 26
  drops a SwiftUI focus request made while the AppKit diff table is first responder. Fixed in
  one place, `focusOnAppear` / `moveKeyboard(to:)`, which asks the AppKit view to give up the
  keyboard first and repeats the request briefly; the palette, the find bar, commit search and
  the range field use it. The keyboard UI test is the check.
- **Shipping toolchain stays 16.4.** Warnings are errors on the 16.4 leg. On the newest
  Xcode they are reported, not fatal: a new compiler's warnings are work for the next toolchain
  move, not a reason to block today's build. A failing test is still a failure there.
- **Rejected.** Running every push on all three legs inside `ci.yml`: it would triple the
  macOS time of the main check. The regression workflow is separate, so a slow or queued
  macOS 26 runner never holds up the main check.
- **Still on a real Mac.** First launch through Gatekeeper, Liquid Glass on macOS 26 and the
  upgrade path need the signed build and a person (R10–R12), with M3-15.

## M3-21 competitor recheck and positioning copy
Decided by Claude, 2026-12-18. Acceptance (WBS): "对比表按当月公开信息复核，定位文案评审通过".

- **Recheck.** The comparison table in design plan §1.2 was checked against each product's own
  pages in December 2026. Most rows still hold; Fork added AI code review, GitLens 19.6 added
  review sessions with viewed marks and comments on unpushed commits, and a group of small
  open-source local review tools appeared. None combines per-commit review status, export and
  re-anchored comments in an offline native Mac app.
- **Positioning.** Per the plan's fallback, the scope stays as it is and the copy stops saying
  that no other tool records reviews; it leads with the full local review record, offline and
  account-free use, and native keyboard-first speed.
- **Where the material is.** The table, the copy draft and the sources are kept outside this
  public repository, for the owner's review of the copy (the second half of the acceptance).

## M3-09 languages for 1.0
Decided by Claude, 2026-12-18; adding the grammars approved by the owner the same day.
Acceptance (WBS): "每种语言有高亮快照测试".

- **What was added.** Fifteen grammars, so every language in the design plan's 1.0 list is
  highlighted: C++, Rust, Go, Java, Kotlin, Shell (Bash), YAML, TOML, HTML, CSS, SQL,
  Verilog/SystemVerilog, Makefile, CMake and Device Tree, beside C, Swift, Python,
  JavaScript, TypeScript/TSX, JSON and Markdown. Objective-C (`.m`) stays plain text; `.mm`
  goes to the C++ grammar.
- **Licences.** Each package's licence file was read before it was vendored; all fifteen are
  MIT, and `ci/sbom.py` checks them on every CI run. The acknowledgements page now lists 25
  components. Versions are pinned in `Grammars/README.md`, which `ci/sbom.py` reads.
- **Which package, where there was a choice.** Kotlin: `tree-sitter-kotlin` 0.3.8 (fwcd), the
  long-standing grammar, rather than the
  `@tree-sitter-grammars/tree-sitter-kotlin` rewrite, which ships no queries. SQL:
  `@derekstride/tree-sitter-sql`, a general-purpose SQL grammar. Verilog: the tree-sitter
  project's own `tree-sitter-verilog` 1.0.0, which also parses SystemVerilog. CMake is not on
  npm, so it comes from the PyPI source distribution of the same grammar. Every grammar uses
  ABI 14 or 15, which the bundled tree-sitter 0.25.10 runtime loads.
- **Size.** The vendored sources grow from 51 MB to 210 MB of generated C; SQL and Verilog
  are 47 MB and 46 MB. Compiled, the new grammars add roughly 45 MB to the app before
  compression, mostly SQL (13 MB) and Verilog (18 MB) parse tables. That was accepted:
  hardware and firmware repositories (persona P3) are the reason Verilog and Device Tree are
  on the list, and the design plan sets no size budget. A grammar that grows past GitHub's
  50 MB file warning will need splitting or trimming then.
- **Queries.** ZoxDiffDesk lets the later pattern win when two capture the same node. Queries
  already written that way were kept (Java, Bash, YAML, SQL, Makefile); the others were
  reordered (Rust, Go, CSS, Device Tree) or fixed where upstream captured too much (TOML's
  whole key-value pair). C++ is the C query followed by the C++ additions, as upstream
  combines them. Kotlin, CMake and Verilog queries were written for ZoxDiffDesk: the Kotlin
  package's query says it is based on nvim-treesitter's Apache-2.0 file and the CMake one is
  in the same style, so both were rewritten to keep the shipped material MIT; the Verilog
  package ships no query. Each file's header says where it came from and what changed.
- **Snapshot tests.** `LanguageSnapshotTests` highlights a short file in each new language
  and checks every span on every line; the expectations were produced by running the same
  grammar and query in py-tree-sitter with the same precedence rule, then read through.
  `pathsReachTheNewGrammars` checks the file names and extensions that pick each grammar
  (for example `CMakeLists.txt`, `Cargo.lock`, `.zshrc`, `.dtsi`, `.overlay`, `.sv`).
- **Not done.** Embedded languages (scripts inside HTML, code in Markdown fences, SQL in
  strings) stay plain: the highlighter runs no injections apart from Markdown's inline
  grammar. That can come after 1.0 without new dependencies.

