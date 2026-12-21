import AppKit
import DiffCore
import ReviewStore
import SwiftUI

/// A comment thread shown under its line, or a comment being written (US-07, design plan §7.6).
struct ThreadView: View {
    let review: CommitReview
    let id: ThreadID

    var body: some View {
        Group {
            if id < 0 {
                if let d = review.drafts[id] { DraftView(review: review, id: id, draft: d) }
            } else if let t = review.thread(id) {
                SavedThreadView(review: review, thread: t, comments: review.comments[id] ?? [])
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: 760, alignment: .leading)
    }
}

/// Markdown shown inline; falls back to the plain text when it does not parse.
struct MarkdownText: View {
    let text: String
    var body: some View {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let md = (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
        Text(md).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
    }
}

/// Text box with a Write / Preview switch and a fixed height, so typing never changes the row.
struct CommentEditor: View {
    @Binding var text: String
    @State private var preview = false
    var placeholder: String
    /// Set while this editor should take the keyboard (`CommitReview.keyboardRequest`).
    var wantsKeyboard = false
    var keyboardTaken: @MainActor () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Picker("", selection: $preview) {
                Text(L("Write")).tag(false)
                Text(L("Preview")).tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            ZStack(alignment: .topLeading) {
                if preview {
                    ScrollView { MarkdownText(text: text.isEmpty ? L("Nothing to preview") : text) }
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    TextEditor(text: $text)
                        .font(.body)
                        .scrollContentBackground(.hidden)
                        .takesKeyboard(.textView, request: wantsKeyboard ? 1 : nil, taken: keyboardTaken)
                        .accessibilityIdentifier("commentEditor")
                    if text.isEmpty {
                        Text(placeholder).foregroundStyle(.tertiary).padding(.leading, 5).allowsHitTesting(false)
                    }
                }
            }
            .padding(6)
            .frame(height: 84)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor)))
        }
    }
}

struct DraftView: View {
    let review: CommitReview
    let id: ThreadID
    let draft: CommitReview.Draft

    var body: some View {
        let text = Binding(get: { review.drafts[id]?.text ?? "" }, set: { review.drafts[id]?.text = $0 })
        VStack(alignment: .leading, spacing: 6) {
            Text(review.draftLabel(draft)).font(.caption).foregroundStyle(.secondary)
            CommentEditor(text: text, placeholder: L("Leave a comment (Markdown)"),
                          wantsKeyboard: review.keyboardRequest == .draft(id)) { review.keyboardTaken(by: .draft(id)) }
            HStack {
                if review.canSuggest(draft) {
                    Button(L("Suggest Change")) { Task { await review.insertSuggestion(id) } }
                        .help(L("Adds the selected lines as a suggestion block for you to edit"))
                }
                Spacer()
                Button(L("Cancel")) { review.cancelDraft(id) }
                Button(L("Comment")) { Task { await review.submitDraft(id) } }
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .disabled(draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.accentColor.opacity(0.6)))
    }
}

struct SavedThreadView: View {
    let review: CommitReview
    let thread: ThreadRecord
    let comments: [CommentRecord]

    private var id: ThreadID { thread.id ?? 0 }
    private var open: Bool { !thread.resolved || review.expandedResolved.contains(id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if thread.resolved {
                    Button { review.toggleExpanded(id) } label: {
                        Image(systemName: open ? "chevron.down" : "chevron.right")
                    }
                    .accessibilityLabel(open ? L("Hide resolved comments") : L("Show resolved comments"))
                    .buttonStyle(.plain)
                    Label(L("Resolved"), systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.caption)
                }
                Text(review.anchorLabel(path: thread.path, side: thread.side, lines: min(thread.lineStart, thread.lineEnd)...max(thread.lineStart, thread.lineEnd)))
                    .font(.caption).foregroundStyle(.secondary)
                Text(comments.count == 1 ? L("1 comment") : L("%d comments", comments.count)).font(.caption).foregroundStyle(.tertiary)
                Spacer()
                Button(thread.resolved ? L("Reopen") : L("Resolve")) {
                    Task { await review.setResolved(!thread.resolved, thread: id) }
                }
                .controlSize(.small)
            }
            if open {
                ForEach(comments, id: \.id) { c in CommentRow(review: review, thread: thread, comment: c) }
                let reply = Binding(get: { review.replies[id] ?? "" }, set: { review.replies[id] = $0 })
                CommentEditor(text: reply, placeholder: L("Reply…"))
                HStack {
                    Spacer()
                    Button(L("Reply")) { Task { await review.sendReply(id) } }
                        .disabled((review.replies[id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor)))
        .opacity(thread.resolved && !open ? 0.7 : 1)
    }
}

struct CommentRow: View {
    let review: CommitReview
    let thread: ThreadRecord
    let comment: CommentRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(comment.author).font(.callout.weight(.semibold))
                Text(comment.createdAt, style: .relative).font(.caption).foregroundStyle(.secondary)
                if comment.editedAt != nil { Text(L("edited")).font(.caption).foregroundStyle(.tertiary) }
                Spacer()
                Menu {
                    Button(L("Edit")) { review.setEditing(comment, true) }
                    Button(L("Delete"), role: .destructive) {
                        if let id = comment.id { Task { await review.delete(id) } }
                    }
                } label: { Image(systemName: "ellipsis") }
                .accessibilityLabel(L("Comment actions"))
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            if let cid = comment.id, review.edits[cid] != nil {
                let text = Binding(get: { review.edits[cid] ?? "" }, set: { review.edits[cid] = $0 })
                CommentEditor(text: text, placeholder: "", wantsKeyboard: review.keyboardRequest == .edit(cid)) {
                    review.keyboardTaken(by: .edit(cid))
                }
                HStack {
                    Spacer()
                    Button(L("Cancel")) { review.setEditing(comment, false) }
                    Button(L("Save")) { Task { await review.saveEdit(comment) } }
                        .buttonStyle(.borderedProminent)
                }
            } else if let block = Suggestion.find(in: comment.bodyMd) {
                if !block.remainder.isEmpty { MarkdownText(text: block.remainder) }
                SuggestionBox(review: review, thread: thread, comment: comment, block: block)
            } else {
                MarkdownText(text: comment.bodyMd)
            }
        }
    }
}

/// A suggested change: the lines that would replace the commented ones, and Copy Patch (1.1-04).
struct SuggestionBox: View {
    let review: CommitReview
    let thread: ThreadRecord
    let comment: CommentRecord
    let block: Suggestion.Block
    @State private var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label(L("Suggested change"), systemImage: "text.badge.plus").font(.caption.weight(.semibold))
                Spacer()
                Button(L("Copy Patch")) { Task { await copy() } }
                    .controlSize(.small)
                    .help(L("Copies a patch you can apply with git apply"))
                    .accessibilityIdentifier("copySuggestionPatch")
            }
            VStack(alignment: .leading, spacing: 0) {
                if block.lines.isEmpty {
                    Text(L("Delete the commented lines")).font(.caption).foregroundStyle(.secondary)
                }
                ForEach(Array(block.lines.enumerated()), id: \.offset) { _, line in
                    Text("+ " + line).font(.system(.callout, design: .monospaced)).foregroundStyle(.green)
                }
            }
            .textSelection(.enabled)
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 4).fill(Color.green.opacity(0.08)))
            if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
        }
    }

    private func copy() async {
        guard let id = thread.id else { return }
        switch await review.suggestionPatch(thread: id, comment: comment) {
        case .success(let patch):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(patch, forType: .string)
            note = L("Patch copied. In Terminal: pbpaste | git apply")
        case .failure(let problem):
            note = Self.message(problem)
        }
    }

    static func message(_ problem: CommitReview.PatchProblem) -> String {
        switch problem {
        case .noSuggestion: L("This comment has no finished suggestion block.")
        case .oldSide: L("Suggestions change the new version, and this comment is on the old one.")
        case .notInDiff: L("This file isn't in the diff any more.")
        case .outdated: L("The commented lines have changed, so the suggestion no longer fits.")
        case .encoding: L("The suggestion can't be written in this file's encoding.")
        case .notUTF8: L("The patch isn't UTF-8 text, so it can't go on the clipboard.")
        case .unchanged: L("The suggestion is the same as the current lines.")
        }
    }
}
