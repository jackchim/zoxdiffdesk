# M0-07 — Can a sandboxed ZoxDiffDesk run git?

Status: **written conclusion for the M0-09 review; recommends confirming D6**.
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

## Findings
Filled in from the CI report once the probe has run (see the gate summary). Expected
results, and why they matter, are below; the gate summary marks any that differ.

| Check | Unsandboxed | Sandboxed (expected) | Consequence |
| --- | --- | --- | --- |
| Launch `/usr/bin/git` | works | shim runs `xcrun`, which reads developer-dir state outside the container | may fail or prompt; cannot be relied on |
| Launch Homebrew git | works | exec allowed, child inherits the sandbox | runs, but with the restrictions below |
| Read a repo outside the container | works | denied without a user-selected bookmark | every repo needs an open-panel grant, re-granted via bookmarks |
| Read `~/.gitconfig` | works | `HOME` is the container; real `~/.gitconfig` unreadable | diffs differ from the terminal (renames, algorithm, attributes) |
| Alternates / worktrees outside the folder | works | denied unless separately granted | some repos fail to open |

## Conclusion
Running the git CLI inside the App Sandbox is not viable for 1.0: even when the binary
launches, git inherits the sandbox, loses the user's global configuration and cannot follow a
repository's links outside the granted folder, so results would silently differ from the
terminal, which defeats D2 (behaviour identical to the user's git).

**Recommendation: confirm D6** (Developer ID, notarisation, Hardened Runtime, no sandbox,
Sparkle updates). A sandboxed Mac App Store edition stays a 2.0 option using an in-process
backend (libgit2) and security-scoped bookmarks, as the plan already says. The least-privilege
rules of §9 (no hooks, filters, textconv, external diff or network; read-only except staging)
apply regardless and are enforced in GitKit with sentinel tests.
