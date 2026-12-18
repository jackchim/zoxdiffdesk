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
