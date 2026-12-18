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
            CommentEditor(text: text, placeholder: L("Leave a comment (Markdown)"))
            HStack {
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
                Text(L("%d comments", comments.count)).font(.caption).foregroundStyle(.tertiary)
                Spacer()
                Button(thread.resolved ? L("Reopen") : L("Resolve")) {
                    Task { await review.setResolved(!thread.resolved, thread: id) }
                }
                .controlSize(.small)
            }
            if open {
                ForEach(comments, id: \.id) { c in CommentRow(review: review, comment: c) }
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
                CommentEditor(text: text, placeholder: "")
                HStack {
                    Spacer()
                    Button(L("Cancel")) { review.setEditing(comment, false) }
                    Button(L("Save")) { Task { await review.saveEdit(comment) } }
                        .buttonStyle(.borderedProminent)
                }
            } else {
                MarkdownText(text: comment.bodyMd)
            }
        }
    }
}
