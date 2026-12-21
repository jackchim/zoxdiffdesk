import DiffCore
import SwiftUI

/// The header above each file: fold chevron, status, path, +/− counts, encoding menu and the
/// "viewed" checkbox (design plan §7.2 area D, US-06, US-08, M1-27).
struct FileHeaderBar: View {
    var info: FileHeaderInfo
    var palette: DiffPalette
    var perform: (DiffAction) -> Void
    var file: Int

    var body: some View {
        HStack(spacing: 8) {
            Button { perform(.toggleCollapsed(file: file)) } label: {
                Image(systemName: info.collapsed || info.viewed ? "chevron.right" : "chevron.down")
                    .frame(width: 14)
            }
            .buttonStyle(.borderless)
            .help(info.collapsed ? L("Expand file") : L("Collapse file"))
            .accessibilityLabel(info.collapsed ? L("Expand file") : L("Collapse file"))
            if let s = info.status {
                Text(String(s))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(statusColor(s))
                    .frame(width: 16)
                    .help(statusHelp(s))
                    .accessibilityLabel(statusHelp(s))
            }
            if let old = info.oldPath {
                Text(verbatim: old).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Image(systemName: "arrow.right").foregroundStyle(.secondary).font(.caption)
                    .accessibilityLabel(L("renamed to"))
            }
            Text(verbatim: info.path).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                .textSelection(.enabled)
            if let sim = info.similarity, info.oldPath != nil {
                Text(L("%d%% similar", sim)).font(.caption).foregroundStyle(.secondary)
            }
            if let mode = info.modeChange {
                Text(verbatim: mode).font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            if info.isGenerated {
                Text(L("Generated")).font(.caption).foregroundStyle(.secondary)
                    .help(L("Lock file or marked linguist-generated; folded by default"))
            }
            Spacer(minLength: 8)
            if info.isImage {
                Button(L("Compare Images")) { perform(.compareImages(file: file)) }
                    .controlSize(.small)
                    .help(L("Show the old and new image side by side, overlaid or with a slider"))
                    .accessibilityIdentifier("compareImages")
            }
            if info.isBinary {
                Text(L("Binary")).font(.caption).foregroundStyle(.secondary)
            } else {
                Text(verbatim: "+\(info.additions)").foregroundStyle(Color(nsColor: .systemGreen)).monospacedDigit()
                    .accessibilityLabel(L("%d lines added", info.additions))
                Text(verbatim: "−\(info.deletions)").foregroundStyle(Color(nsColor: .systemRed)).monospacedDigit()
                    .accessibilityLabel(L("%d lines deleted", info.deletions))
            }
            encodingMenu
            Toggle(L("Viewed"), isOn: Binding(get: { info.viewed }, set: { _ in perform(.toggleViewed(file: file)) }))
                .toggleStyle(.checkbox)
                .help(L("Mark as viewed (V)"))
        }
        .font(.system(size: 12))
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(Color(nsColor: palette.fileHeaderBackground.over(palette.background).nsColor))
        .overlay(alignment: .top) { Rectangle().fill(Color(nsColor: palette.separator.nsColor)).frame(height: 1) }
        .overlay(alignment: .bottom) { Rectangle().fill(Color(nsColor: palette.separator.nsColor)).frame(height: 1) }
    }

    @ViewBuilder private var encodingMenu: some View {
        if !info.isBinary {
            Menu {
                Button { perform(.setEncoding(file: file, id: nil)) } label: {
                    if info.encodingChoice == nil { Image(systemName: "checkmark") }
                    Text(L("Automatic"))
                }
                Divider()
                ForEach(TextDecoding.choices) { c in
                    Button { perform(.setEncoding(file: file, id: c.id)) } label: {
                        if info.encodingChoice == c.id { Image(systemName: "checkmark") }
                        Text(verbatim: c.displayName)
                    }
                }
            } label: {
                Text(info.encodingUnknown ? L("%@ (unknown encoding)", info.encodingName) : info.encodingName)
                    .font(.caption)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(L("Text encoding for this file"))
        }
    }

    private func statusColor(_ s: Character) -> Color {
        switch s {
        case "A": Color(nsColor: .systemGreen)
        case "D": Color(nsColor: .systemRed)
        case "R", "C": Color(nsColor: .systemBlue)
        default: Color(nsColor: .systemOrange)
        }
    }

    private func statusHelp(_ s: Character) -> String {
        switch s {
        case "A": L("Added")
        case "D": L("Deleted")
        case "R": L("Renamed")
        case "C": L("Copied")
        case "T": L("Type changed")
        default: L("Modified")
        }
    }
}

/// The bar for lines hidden between hunks (US-06): 20 down, 20 up, or all.
struct ExpanderBar: View {
    var file: Int
    var gap: LineGap
    var palette: DiffPalette
    var perform: (DiffAction) -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "ellipsis").foregroundStyle(.secondary).accessibilityHidden(true)
            Text(gap.count == 1 ? L("1 hidden line") : L("%d hidden lines", gap.count)).foregroundStyle(.secondary)
            if gap.count > ContextExpansion.step {
                if gap.beforeHunk > 0 {
                    button(L("Show 20 below"), "arrow.down", .down)
                }
                button(L("Show 20 above"), "arrow.up", .up)
            }
            button(L("Show all"), "arrow.up.and.down", .all)
            Spacer()
        }
        .font(.system(size: 11))
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(Color(nsColor: palette.hunkHeaderBackground.over(palette.background).nsColor))
    }

    private func button(_ title: String, _ icon: String, _ d: ContextExpansion.Direction) -> some View {
        Button { perform(.expand(file: file, gap: gap, direction: d)) } label: {
            Label(title, systemImage: icon)
        }
        .buttonStyle(.borderless)
    }
}

/// Stands in for a file's lines when they are not shown.
struct PlaceholderBar: View {
    var file: Int
    var reason: Placeholder
    var palette: DiffPalette
    var perform: (DiffAction) -> Void

    var body: some View {
        HStack(spacing: 10) {
            switch reason {
            case .binary:
                Text(L("Binary file not shown"))
            case .noContentChange:
                Text(L("No content changes"))
            case .tooLarge(let n):
                Text(L("Large diff (%d lines) not shown", n))
                Button(L("Load diff")) { perform(.showLarge(file: file)) }
            case .collapsed:
                Text(L("Collapsed"))
                Button(L("Expand")) { perform(.toggleCollapsed(file: file)) }
            case .viewed:
                Text(L("Viewed, collapsed"))
                Button(L("Show")) { perform(.peek(file: file)) }
            case .lfsPointer(let old, let new):
                LFSSummary(old: old, new: new)
                Button(L("Show pointer")) { perform(.showPointerText(file: file)) }
            case .submodule(let change):
                SubmoduleSummary(change: change)
                Button(L("Show text")) { perform(.showPointerText(file: file)) }
            }
            Spacer()
        }
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(Color(nsColor: palette.background.nsColor))
    }
}

extension PlaceholderBar {
    /// Commits a submodule summary lists before "and N more" (1.1-02).
    static let submoduleCommitLimit = 10

    /// Row height for a placeholder: one line, plus one per listed submodule commit.
    static func height(_ reason: Placeholder) -> CGFloat {
        guard case .submodule(let change) = reason, case .commits(let added, let removed, let truncated)? = change.log
        else { return 40 }
        let listed = min(added.count + removed.count, submoduleCommitLimit)
        let more = truncated || added.count + removed.count > submoduleCommitLimit ? 1 : 0
        return 40 + CGFloat(listed + more) * 17
    }
}

/// Short form of an object name for summaries.
func shortID(_ hex: String) -> String { String(hex.prefix(8)) }

/// "Git LFS object · 1.2 MB → 1.5 MB · sha256 1a2b3c4d → 5e6f7a8b" (1.1-01).
struct LFSSummary: View {
    var old: LFSPointer?
    var new: LFSPointer?

    private func size(_ p: LFSPointer) -> String { ByteCountFormatter.string(fromByteCount: p.size, countStyle: .file) }

    var body: some View {
        Label {
            switch (old, new) {
            case let (o?, n?) where o.oid == n.oid:
                Text(L("Git LFS object, unchanged: %@ · sha256 %@", size(n), shortID(n.oid)))
            case let (o?, n?):
                Text(L("Git LFS object: %@ → %@ · sha256 %@ → %@", size(o), size(n), shortID(o.oid), shortID(n.oid)))
            case let (nil, n?):
                Text(L("Git LFS object added: %@ · sha256 %@", size(n), shortID(n.oid)))
            case let (o?, nil):
                Text(L("Git LFS object removed: %@ · sha256 %@", size(o), shortID(o.oid)))
            case (nil, nil):
                Text(L("Git LFS object"))
            }
        } icon: {
            Image(systemName: "externaldrive")
        }
        .textSelection(.enabled)
    }
}

/// "Submodule · 1a2b3c4d → 5e6f7a8b · 3 new commits", then the commits (1.1-02).
struct SubmoduleSummary: View {
    var change: SubmoduleChange

    private var headline: String {
        switch (change.old, change.new) {
        case let (o?, n?) where o == n: L("Submodule at %@", shortID(n.hex))
        case let (o?, n?): L("Submodule: %@ → %@", shortID(o.hex), shortID(n.hex))
        case let (nil, n?): L("Submodule added at %@", shortID(n.hex))
        case let (o?, nil): L("Submodule removed, was at %@", shortID(o.hex))
        case (nil, nil): L("Submodule")
        }
    }

    private var detail: String? {
        switch change.log {
        case .commits(let added, let removed, let truncated)?:
            if removed.isEmpty { return truncated ? L("new commits: more than %d", added.count) : L("new commits: %d", added.count) }
            if added.isEmpty { return truncated ? L("rewound, commits removed: more than %d", removed.count) : L("rewound, commits removed: %d", removed.count) }
            return L("new commits: %d, removed: %d", added.count, removed.count)
        case .notCheckedOut?: return L("not checked out, so its commits are not listed")
        case .missingCommits?: return L("its checkout does not have these commits")
        case nil: return nil
        }
    }

    private var listed: [(sign: String, commit: SubmoduleCommit)] {
        guard case .commits(let added, let removed, _)? = change.log else { return [] }
        return Array((added.map { ("+", $0) } + removed.map { ("−", $0) }).prefix(PlaceholderBar.submoduleCommitLimit))
    }

    private var more: Int? {
        guard case .commits(let added, let removed, let truncated)? = change.log else { return nil }
        let total = added.count + removed.count
        if total > PlaceholderBar.submoduleCommitLimit { return total - PlaceholderBar.submoduleCommitLimit }
        return truncated ? 0 : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label {
                HStack(spacing: 6) {
                    Text(headline)
                    if let detail { Text("· " + detail) }
                    if change.dirty { Text("· " + L("has uncommitted changes")) }
                }
            } icon: {
                Image(systemName: "shippingbox")
            }
            ForEach(Array(listed.enumerated()), id: \.offset) { _, item in
                Text(verbatim: "\(item.sign) \(shortID(item.commit.oid.hex))  \(item.commit.subject)")
                    .font(.system(size: 11, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            if let more {
                Text(more > 0 ? L("and %d more", more) : L("and more"))
                    .font(.system(size: 11))
            }
        }
        .textSelection(.enabled)
    }
}
