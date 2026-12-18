# M0-07 — Can a sandboxed ZoxDiffDesk run git?

Status: **written conclusion for the M0-09 review; recommends confirming D6**. Findings below are from CI, not expectations.
Evidence: `ci/sandbox-experiment.sh` (macOS CI job "Sandbox experiment", report in the
`macos-reports` artifact as `sandbox-probe.md`).

## Question
D6 proposes Developer ID + notarisation, Hardened Runtime, **no App Sandbox**. M0-07 checks
whether the sandbox would be workable after all, which would open the Mac App Store.

## What the app needs from git
1. Start a git executable: `/usr/bin/git` (an `xcrun` shim into the Command Line Tools) or
   Homebrew's `/opt/homebrew/bin/git`.
2. Read any repository the user opens, including `.git` internals, worktrees and alternates
   that live outside the opened folder.
3. Read `~/.gitconfig`, `$XDG_CONFIG_HOME/git/config`, the system config and attributes, so
   diffs match the user's terminal (diff algorithm, rename limits, `core.quotePath` …).
4. Later (M2): write the index for staging.

## Experiment
A small probe runs `git --version`, `log`, `diff-tree`, `status` and `config --global --list`
against a repository in a temporary folder, once unsandboxed and once ad-hoc signed with
`com.apple.security.app-sandbox` + `files.user-selected.read-only`.

What the experiment can show in CI: whether a sandboxed process can launch each git, whether
git inside the inherited sandbox can read a repository outside the container, and where `HOME`
points. What it cannot show: security-scoped bookmarks from a real open panel (needs a user),
App Store review outcomes.

## Findings (macOS 15.8.3 arm64 CI runner, run of 2026-12-17)

The sandboxed probe ran from an ad-hoc signed app bundle with `app-sandbox` and
`files.user-selected.read-only`; the unsandboxed probe is the same binary without entitlements.
Raw output: `sandbox-probe.md` in the `macos-reports` artifact and the job log.

| Check | Unsandboxed | Sandboxed (observed) | Consequence |
| --- | --- | --- | --- |
| `HOME` | `/Users/runner` | `~/Library/Containers/dev.zoxdiffdesk.sandboxprobe/Data` | git would read the container's empty config, not the user's `~/.gitconfig` |
| Read a repo outside the container | ok | **denied** | every repository needs an open-panel grant kept as a security-scoped bookmark |
| `/usr/bin/git` (Apple Git 2.39.5) | all commands ok | **every command fails**: `xcrun: error: cannot be used within an App Sandbox.` | the system git cannot be used at all |
| Homebrew `/opt/homebrew/bin/git` (2.56.1) | all commands ok | **not visible**: launch fails with "file doesn't exist" | user-installed git cannot be used without further exceptions |
| `git config --global --list` | shows the user's settings | not reachable (no git runs) | — |

Not tested in CI: a real open-panel grant, and a git binary bundled inside the app. A bundled git
would still inherit the sandbox, read the container's `HOME`, and need grants for every repository
plus its alternates and worktrees, so diffs could differ from the user's terminal.

## Conclusion
Running the git CLI inside the App Sandbox is not viable for 1.0: the system git refuses to
run (`xcrun` is blocked in the sandbox), Homebrew's git is not visible, and the repository itself
is unreadable without a grant. Even a bundled git would inherit the sandbox, loses the user's global configuration and cannot follow a
repository's links outside the granted folder, so results would silently differ from the
terminal, which defeats D2 (behaviour identical to the user's git).

**Recommendation: confirm D6** (Developer ID, notarisation, Hardened Runtime, no sandbox,
Sparkle updates). A sandboxed Mac App Store edition stays a 2.0 option using an in-process
backend (libgit2) and security-scoped bookmarks, as the plan already says. The least-privilege
rules of §9 (no hooks, filters, textconv, external diff or network; read-only except staging)
apply regardless and are enforced in GitKit with sentinel tests.
