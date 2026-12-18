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

## M2-07 / M2-26 benchmarks without a benchmark Mac
The owner chose on 2026-12-17 to leave the benchmark Mac undecided for now ("先暂不定"). Claude
decided how the benchmarks run until then, 2026-12-17.

- **Repositories** (`Tools/bench-repos.py`): the set design plan §8 names. Linux and the Swift
  compiler are shallow clones (300 commits) of fixed tags, so they never move. The binary-heavy
  hardware repository and the 100,000-file monorepo are made from a fixed seed with
  `git fast-import`, because no public repository of either kind stays the same and is small
  enough to clone every night. Their commit ids are the same on every run.
- **Measurements** (`zdd-bench repo`): first page of the log, the whole log, the 20 newest
  diffs with unified and split rows, and working-tree status on the monorepo. One warm-up,
  then 10 runs; median, p95 and CV; runs on a hot Mac dropped; a metric with CV above 5% is
  measured again and marked unstable if it still is (§8 "重复与统计").
- **Cached repositories.** CI keeps the four repositories in its cache. A restored copy has
  new file times, which made the 100,000-file status check rehash every file and time out, so
  `Tools/bench-repos.py` refreshes the index of a kept work tree first. A user's repository
  already has a current index, so this measures the status check as they see it. Checked
  locally: with every file's time changed, the unstaged check took 2.3 s on each call; after
  the refresh, 0.5 s. The app itself never writes the index, so a work tree whose files all
  get new times stays slow in the app until something like `git status` refreshes it; that is
  left as it is for now and noted here.
- **Gate** (`ci/bench-gate.py`): tonight's median over the median of the last 7 days. On
  GitHub's shared Macs it flags above 10% and fails only above 2x, the rule the owner approved
  for the other CI timing checks, because shared runners swing by 50%. The numbers are
  indicative only and say nothing about whether a target is met.
- **When the benchmark Mac comes:** run the same workflow on it with
  `ci/bench-gate.py --fail 1.10 --same-host` and `Tools/bench-machine-check.sh --strict`, which
  gives the plan's 10% gate and the M2-26 check (CV below 5% over 10 runs). The repository is
  public, so its runner should only take scheduled and hand-started runs, never pull requests
  from forks; that and registering the runner are the owner's to do.
- **M2-26 machine check** (`Tools/bench-machine-check.sh`) prints the §8 conditions (power, low
  power mode, CPU speed limit, Spotlight, other apps) and the machine details. It reads only and
  changes no settings.

## Commit list order: git's default order, not `--topo-order`
Found by the first M2-07 benchmark run and decided by Claude, 2026-12-17.

- **What the benchmark showed.** The first page of the log took about 6.9 s on the Linux
  repository and 0.86 s on the Swift one (GitHub's shared Mac, indicative), against 8 ms on the
  synthetic repositories. The whole log of 10,000 commits took about the same time, so nearly
  all of it was git working before it printed anything.
- **Cause.** `CLIGitBackend.log` passed `--topo-order`, as design plan §6 and appendix A.3 say.
  With that option (and with `--date-order`) git walks the whole history before it prints the
  first commit, unless it can use the generation numbers in a commit-graph file. A fresh clone
  has no commit-graph file, and a shallow clone can't use one. Measured with git 2.43 on Linux:
  the Swift shallow clone (114,371 commits) took 0.84 s for 200 commits with `--topo-order` and
  0.02 s without, commit-graph or not; a full 100,000-commit linear history took 0.48 s with
  `--topo-order` and no commit-graph, 0.02 s with one, and 0.02 s without the option either way.
- **Decision.** The log uses git's default order (newest commit date first, streamed), for every
  repository. The first page then costs the same whatever the size of the history, which is what
  the 500-commit first page in §8 needs.
- **Rejected: topological order only when a commit-graph is usable.** The order would change the
  moment `git gc` writes the file, and `--skip` pages taken before and after would no longer
  join up. One order everywhere is simpler to test.
- **What it costs.** Default order follows commit dates, so in a history with clock skew a
  parent can be listed above its child, and the commits of a side branch are interleaved with
  the main line by date instead of being kept together. Neither matters to the list as it is
  today; the lane graph (§6, simplified in 1.0) is not built yet. When it is, it either copes with
  date order or asks for `--topo-order` only where `git commit-graph verify` shows it is cheap.
- **Benchmarks after the change.** The first page fell from about 6.9 s to 31-38 ms on Linux
  and from 0.86 s to 17-21 ms on Swift. `diff_20` on Linux rose from about 0.4 s to 1.1 s
  because it now reads a different set of commits: the 20 newest by date rather than by
  topology, which in the Linux history are probably mostly merges, each diffed against its
  first parent. That is the same work the app now does for the first commits a user sees, so
  it is a new baseline, not a regression. `zdd-bench repo` now stores a fingerprint of the
  commits `diff_20` read, and `ci/bench-gate.py` compares a metric only with runs that read
  the same commits.
- **Contract.** `GitBackend.log` keeps its signature, so C1 is unchanged; the order was never
  part of the contract. The arguments now come from `CLIGitBackend.logArguments`, and
  `BackendTests.logPagesStreamInDefaultOrder` checks that no ordering option comes back and that
  pages of a merged history join up. docs/contracts.md lists this as a difference from the plan.
