import SwiftUI

/// The image comparison sheet (1.1-07, US-17b): the old and new versions side by side,
/// overlaid with an opacity control, or split by a slider.
struct ImageCompareView: View {
    /// How the two versions are shown.
    enum Mode: String, CaseIterable, Identifiable {
        case sideBySide, overlay, slider
        var id: String { rawValue }
        var title: String {
            switch self {
            case .sideBySide: L("Side by Side")
            case .overlay: L("Overlay")
            case .slider: L("Slider")
            }
        }
    }

    let comparison: ImageComparison
    let close: () -> Void
    @State private var mode: Mode = .sideBySide
    @State private var opacity = 0.5
    @State private var split = 0.5

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(verbatim: comparison.path).font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer()
                Picker(L("Show"), selection: $mode) {
                    ForEach(Mode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .fixedSize()
                .disabled(comparison.old.picture == nil || comparison.new.picture == nil)
                .accessibilityIdentifier("imageCompareMode")
            }
            .padding(10)
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(10)
            Divider()
            HStack(alignment: .top) {
                ImageFacts(title: L("Before"), version: comparison.old)
                Spacer()
                if mode == .overlay, both != nil {
                    Slider(value: $opacity, in: 0...1) { Text(L("New image opacity")) }
                        .frame(width: 220)
                        .accessibilityIdentifier("imageOpacity")
                } else if mode == .slider, both != nil {
                    Slider(value: $split, in: 0...1) { Text(L("Divider position")) }
                        .frame(width: 220)
                        .accessibilityIdentifier("imageSplit")
                }
                Spacer()
                ImageFacts(title: L("After"), version: comparison.new)
                Button(L("Done"), action: close).keyboardShortcut(.cancelAction)
            }
            .padding(10)
        }
        .frame(minWidth: 640, idealWidth: 900, minHeight: 480, idealHeight: 640)
    }

    private var both: (ImageDecoding.Picture, ImageDecoding.Picture)? {
        guard let o = comparison.old.picture, let n = comparison.new.picture else { return nil }
        return (o, n)
    }

    @ViewBuilder private var content: some View {
        if let pair = both, mode != .sideBySide {
            let (old, new) = pair
            GeometryReader { geo in
                let size = Self.fit(old: old, new: new, in: geo.size)
                ZStack {
                    Checkerboard()
                    Self.image(old)
                    if mode == .overlay {
                        Self.image(new).opacity(opacity)
                    } else {
                        Self.image(new).mask(alignment: .leading) {
                            Rectangle().frame(width: size.width * (1 - split))
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        Rectangle().fill(Color.accentColor).frame(width: 2)
                            .position(x: size.width * split, y: size.height / 2)
                            .accessibilityHidden(true)
                    }
                }
                .frame(width: size.width, height: size.height)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                    guard mode == .slider, size.width > 0 else { return }
                    split = min(max(g.location.x / size.width, 0), 1)
                })
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(mode == .overlay ? L("Old and new image overlaid") : L("Old and new image split by a slider"))
        } else {
            HStack(spacing: 10) {
                Panel(version: comparison.old)
                Panel(version: comparison.new)
            }
        }
    }

    /// Both versions are drawn into one frame, as wide and as tall as the larger of the two and
    /// fitted to the space (never enlarged past 4×); each is centred in it.
    static func fit(old: ImageDecoding.Picture, new: ImageDecoding.Picture, in space: CGSize) -> CGSize {
        let w = CGFloat(max(old.pixelWidth, new.pixelWidth)), h = CGFloat(max(old.pixelHeight, new.pixelHeight))
        guard w > 0, h > 0, space.width > 0, space.height > 0 else { return .zero }
        let scale = min(space.width / w, space.height / h, 4)
        return CGSize(width: w * scale, height: h * scale)
    }

    static func image(_ p: ImageDecoding.Picture) -> some View {
        Image(decorative: p.image, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
    }

    /// One version in the side-by-side layout.
    struct Panel: View {
        let version: ImageComparison.Version

        var body: some View {
            ZStack {
                switch version {
                case .loading:
                    ProgressView()
                case .absent:
                    Text(L("No file")).foregroundStyle(.secondary)
                case .picture(let p):
                    ZStack {
                        Checkerboard()
                        ImageCompareView.image(p)
                    }
                    .aspectRatio(CGFloat(p.pixelWidth) / CGFloat(max(p.pixelHeight, 1)), contentMode: .fit)
                case .problem(let problem):
                    Text(ImageCompareView.message(problem)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// The size and format line under each side.
    struct ImageFacts: View {
        let title: String
        let version: ImageComparison.Version

        var body: some View {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.caption.weight(.semibold))
                if let p = version.picture {
                    Text(L("%d × %d px", p.pixelWidth, p.pixelHeight)).font(.caption).monospacedDigit()
                    Text(verbatim: Self.details(p)).font(.caption).foregroundStyle(.secondary)
                }
            }
        }

        static func details(_ p: ImageDecoding.Picture) -> String {
            var parts = [p.formatName, ByteCountFormatter.string(fromByteCount: Int64(p.byteCount), countStyle: .file)]
            if p.frameCount > 1 { parts.append(L("first of %d frames", p.frameCount)) }
            return parts.joined(separator: " · ")
        }
    }

    /// Why a version is not shown, in the user's words.
    static func message(_ problem: ImageDecoding.Problem) -> String {
        switch problem {
        case .tooLarge(let bytes):
            L("Not shown: the file is %@, over the %@ limit.",
              ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file),
              ByteCountFormatter.string(fromByteCount: Int64(ImageDecoding.byteLimit), countStyle: .file))
        case .tooManyPixels(let w, let h):
            L("Not shown: %d × %d px is over the limit of %d megapixels.", w, h, ImageDecoding.pixelLimit / 1_000_000)
        case .unsupported:
            L("Not shown: this is not a PNG, JPEG, GIF, HEIC, WebP, TIFF or BMP image.")
        case .unreadable:
            L("Not shown: the image could not be read.")
        case .missing:
            L("Not shown: this version is not in the repository.")
        }
    }
}

/// The light and dark squares behind a transparent image.
struct Checkerboard: View {
    var body: some View {
        Canvas { context, size in
            let cell: CGFloat = 8
            var path = Path()
            var y: CGFloat = 0, row = 0
            while y < size.height {
                var x: CGFloat = row.isMultiple(of: 2) ? 0 : cell
                while x < size.width {
                    path.addRect(CGRect(x: x, y: y, width: cell, height: cell))
                    x += cell * 2
                }
                y += cell; row += 1
            }
            context.fill(path, with: .color(Color.secondary.opacity(0.15)))
        }
        .accessibilityHidden(true)
    }
}
