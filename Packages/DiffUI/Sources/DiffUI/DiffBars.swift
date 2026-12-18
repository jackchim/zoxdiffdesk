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
            Text(L("%d hidden lines", gap.count)).foregroundStyle(.secondary)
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
