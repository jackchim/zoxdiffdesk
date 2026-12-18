# Getting started with ZoxDiffDesk

ZoxDiffDesk shows the changes in a local git repository the way a code review site does, and
keeps your review (comments, viewed files, approval) on your Mac. It needs macOS 15 and git
2.30 or later. The same guide is in the app under Help > Getting Started.

1. **Open a repository.** Press ⌘O, or drop a folder from Finder onto the window. Recent
   repositories stay in the sidebar. If the repository's own settings name commands for git to
   run (such as filters), the app lists them and opens it in safe mode unless you trust them.
   Hooks never run.
2. **Pick what to review.** Choose a commit in the list, a branch or tag in the sidebar, or
   type a range such as `main..feature` (⇧⌘R). Uncommitted Changes in the sidebar shows
   what you have not committed yet. Search the commit messages with ⌥⌘F.
3. **Read the changes.** J and K move between commits, `]` and `[` between files, N and P
   between hunks. ⌘1 and ⌘2 switch between unified and split view. ⌘F finds text in the
   diff, ⌘G goes to the next match, and ⌘L goes to a line.
4. **Leave comments.** Click a line number to comment on that line, then Shift-click another
   number to cover a range. Comments are kept on this Mac.
5. **Finish the review.** Press V as you finish each file; the header counts viewed files.
   Then press ⌥A to approve or ⌥R to request changes.
6. **Share it.** Export the review as Markdown (⇧⌘E) or JSON, and paste it into a pull
   request, an issue or a chat. Review > Export All Reviews keeps a backup of every review
   in the repository.

Everything else is in the command palette: press ⇧⌘P and type part of a command's name.
Every shortcut is listed under Help > Keyboard Shortcuts (⌘/) and in
[shortcuts.md](shortcuts.md).

## Privacy

The app sends nothing over the network. Help > Generate Diagnostic Report makes a zip with
versions, settings and logs, without source code, commit messages or comments, for you to
send if you choose. After a crash, the app can offer to make one (Settings > Privacy).
