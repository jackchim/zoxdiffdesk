import AppKit
import GitKit
import SwiftUI

/// The buttons of the error alert: the problem's actions, then OK (M2-23).
struct ProblemButtons: View {
    let model: RepositoryModel

    var body: some View {
        if let p = model.problem {
            ForEach(Array(p.actions.enumerated()), id: \.offset) { _, action in
                Button(RootActions.title(action)) { RootActions.perform(action, model) }
            }
        }
        Button(L("OK"), role: .cancel) { model.dismissError() }
    }
}

/// Shown instead of an alert when git is missing or too old (§4.8): the two ways to install
/// it, and choosing one by hand. Nothing is installed or changed by the app.
struct GitSetupSheet: View {
    let model: RepositoryModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(model.problem?.title ?? L("git isn't installed"), systemImage: "wrench.and.screwdriver")
                .font(.title2.weight(.semibold))
            Text(model.problem?.message ?? "").fixedSize(horizontal: false, vertical: true)
            GroupBox(L("Xcode command line tools")) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("Apple's developer tools include git. Run this in Terminal and follow the prompts; Software Update keeps it current."))
                        .fixedSize(horizontal: false, vertical: true)
                    CommandText(command: "xcode-select --install")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            GroupBox(L("Homebrew")) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("If you use Homebrew, install or update its git:")).fixedSize(horizontal: false, vertical: true)
                    CommandText(command: "brew install git")
                    CommandText(command: "brew upgrade git")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text(L("ZoxDiffDesk needs git %@ or later. It looks in /opt/homebrew/bin, /usr/local/bin and the command line tools, or uses the git you choose.",
                   "\(GitVersion.minimum)"))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(L("Choose git…")) { RootActions.chooseGit(model) }
                Spacer()
                Button(L("Cancel"), role: .cancel) { model.dismissError() }
                Button(L("Try Again")) { Task { await model.retry() } }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 500)
    }
}

/// A Terminal command with a copy button.
struct CommandText: View {
    let command: String

    var body: some View {
        HStack {
            Text(verbatim: command).font(.body.monospaced()).textSelection(.enabled)
            Spacer()
            Button(L("Copy")) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
            }
            .controlSize(.small)
        }
        .padding(6)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 5))
    }
}

/// Files of the diff that git could not read (§4.8: missing objects of a partial clone, or
/// damaged ones). The rest of the diff is shown below it.
struct UnreadableFilesCard: View {
    let files: [CommitReview.UnreadableFile]

    var body: some View {
        if let first = files.first {
            VStack(alignment: .leading, spacing: 4) {
                Label(first.problem.title, systemImage: "exclamationmark.triangle").font(.callout.weight(.semibold))
                Text(first.problem.message).font(.callout).fixedSize(horizontal: false, vertical: true)
                Text(verbatim: names).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(3)
                Button(L("Copy Details")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(files.map { "\($0.path): \($0.problem.code) \($0.problem.details)" }
                        .joined(separator: "\n"), forType: .string)
                }
                .controlSize(.small)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.12))
        }
    }

    private var names: String {
        let shown = files.prefix(5).map(\.path).joined(separator: ", ")
        return files.count > 5 ? shown + " " + L("and %d more", files.count - 5) : shown
    }
}

/// A change that could not be saved; what was typed stays and is saved again.
struct SaveProblemBanner: View {
    let review: CommitReview
    let problem: Problem

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "externaldrive.badge.exclamationmark").foregroundStyle(.orange)
            Text(problem.message).font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer()
            if problem.actions.contains(.retry) {
                Button(L("Try Again")) { Task { await review.saveAgain() } }.controlSize(.small)
            } else if problem.actions.contains(.restoreBackup) {
                Button(L("Restore a Backup…")) {
                    NSApp?.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
                }
                .controlSize(.small)
            }
        }
        .padding(8)
        .background(Color.orange.opacity(0.12))
    }
}
