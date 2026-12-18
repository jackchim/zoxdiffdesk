@testable import AppFeature
import CoreGraphics
import DiffCore
import Foundation
import ImageIO
import Testing
import TestSupport
import UniformTypeIdentifiers

/// Small images made with ImageIO for the 1.1-07 tests.
enum ImageFixtures {
    /// A 3 × 2 lossless WebP made with Pillow (ImageIO decodes WebP but cannot write it).
    static let webp = Data(base64Encoded: "UklGRiQAAABXRUJQVlA4TBcAAAAvAkAAEA8Q+z//D/yPCgSStnjbH9H/4AA=") ?? Data()

    static func image(width: Int, height: Int, red: CGFloat) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(red: red, green: 0.2, blue: 1 - red, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }

    static func encode(width: Int, height: Int, as type: UTType, red: CGFloat = 1) -> Data? {
        guard let image = image(width: width, height: height, red: red) else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out as CFMutableData, type.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }

    /// Whether this Mac can write the format (HEIC needs an encoder some machines lack).
    static func canEncode(_ type: UTType) -> Bool { encode(width: 4, height: 4, as: type) != nil }
}

/// 1.1-07 (US-17b): changed images decode within limits and open in the comparison sheet.
struct ImageDecodingTests {
    @Test(arguments: [UTType.png, .jpeg, .gif, .tiff, .bmp])
    func decodesEachFormat(type: UTType) throws {
        let data = try #require(ImageFixtures.encode(width: 7, height: 5, as: type))
        let p = try ImageDecoding.decode(data).get()
        #expect(p.pixelWidth == 7 && p.pixelHeight == 5)
        #expect(p.typeIdentifier == type.identifier)
        #expect(p.image.width == 7 && p.image.height == 5)
        #expect(p.byteCount == data.count && p.frameCount == 1)
    }

    @Test func decodesWebP() throws {
        let p = try ImageDecoding.decode(ImageFixtures.webp).get()
        #expect(p.pixelWidth == 3 && p.pixelHeight == 2)
        #expect(p.typeIdentifier == UTType.webP.identifier)
    }

    @Test(.enabled(if: ImageFixtures.canEncode(.heic)))
    func decodesHEIC() throws {
        let data = try #require(ImageFixtures.encode(width: 64, height: 32, as: .heic))
        let p = try ImageDecoding.decode(data).get()
        #expect(p.pixelWidth == 64 && p.pixelHeight == 32)
        #expect(p.typeIdentifier == UTType.heic.identifier)
    }

    /// An icon file (here a Windows icon wrapping a PNG, which ImageIO reads) is an image
    /// ImageIO knows but not one of the seven formats, so it is not decoded.
    @Test func refusesOtherFormats() throws {
        let png = try #require(ImageFixtures.encode(width: 16, height: 16, as: .png))
        var ico = Data([0, 0, 1, 0, 1, 0, 16, 16, 0, 0, 1, 0, 32, 0])
        for n in [UInt32(png.count), 22] { withUnsafeBytes(of: n.littleEndian) { ico.append(contentsOf: $0) } }
        ico.append(png)
        switch ImageDecoding.decode(ico) {
        case .success: Issue.record("an icon file was decoded")
        case .failure(.unsupported(let type)): #expect(type.map { !ImageDecoding.allowedTypes.contains($0) } ?? true)
        case .failure(let other): #expect(other == .unreadable)
        }
    }

    @Test func refusesBytesThatAreNotAnImage() throws {
        #expect(ImageDecoding.decode(Data("not an image at all".utf8)) == .failure(.unreadable))
        let png = try #require(ImageFixtures.encode(width: 7, height: 5, as: .png))
        #expect((try? ImageDecoding.decode(png.prefix(8)).get()) == nil)
        #expect((try? ImageDecoding.decode(Data()).get()) == nil)
    }

    @Test func limitsAreCheckedBeforeDecoding() throws {
        let png = try #require(ImageFixtures.encode(width: 100, height: 50, as: .png))
        #expect(ImageDecoding.decode(png, byteLimit: 10) == .failure(.tooLarge(bytes: png.count)))
        #expect(ImageDecoding.decode(png, pixelLimit: 4999) == .failure(.tooManyPixels(width: 100, height: 50)))
        let small = try ImageDecoding.decode(png, displayLimit: 20).get()
        #expect(small.pixelWidth == 100 && small.image.width == 20 && small.image.height == 10)
    }

    @Test func imagePathsByExtension() {
        for path in ["a.png", "dir/B.JPG", "x.jpeg", "y.Gif", "z.heic", "h.heif", "w.webp", "t.tif", "t.tiff", "b.bmp", ".png"] {
            #expect(ImageDecoding.isImagePath(path), "\(path)")
        }
        for path in ["a.svg", "a.pdf", "png", "a.png.txt", "dir.png/file", "a.", "a.psd"] {
            #expect(!ImageDecoding.isImagePath(path), "\(path)")
        }
    }
}

extension Result where Success == ImageDecoding.Picture, Failure == ImageDecoding.Problem {
    static func == (lhs: Self, rhs: Self) -> Bool {
        switch (lhs, rhs) {
        case (.failure(let a), .failure(let b)): a == b
        case (.success(let a), .success(let b)): a === b
        default: false
        }
    }
}

@MainActor
struct ImageCompareReviewTests {
    @Test func comparesBothVersionsOfEachChangedImage() async throws {
        let repo = try TestRepo()
        try repo.write("a.png", data: try #require(ImageFixtures.encode(width: 4, height: 3, as: .png, red: 1)))
        try repo.write("gone.gif", data: try #require(ImageFixtures.encode(width: 2, height: 2, as: .gif)))
        try repo.write("notes.png", "this is text, not an image\n")
        try repo.write("b.txt", "one\n")
        try repo.commit("One")
        try repo.write("a.png", data: try #require(ImageFixtures.encode(width: 6, height: 5, as: .png, red: 0)))
        try repo.run(["rm", "-q", "gone.gif"])
        try repo.write("new.webp", data: ImageFixtures.webp)
        try repo.write("notes.png", "still text\n")
        try repo.write("b.txt", "two\n")
        try repo.commit("Two")

        let launch = try Launch(env: try AppEnvironment())
        let review = try await launch.open(repo.url)
        func index(_ path: String) throws -> Int {
            try #require(review.files.firstIndex { $0.raw?.newPath.description == path || $0.raw?.oldPath.description == path })
        }
        let a = try index("a.png"), gone = try index("gone.gif"), new = try index("new.webp")
        let text = try index("notes.png"), plain = try index("b.txt")
        #expect(launch.counter.count("blobSize") == 0)
        for f in [a, gone, new] {
            #expect(review.isImage(file: f) && review.header(file: f).isImage)
        }
        for f in [text, plain] {
            #expect(!review.isImage(file: f) && !review.header(file: f).isImage)
        }

        await review.handle(.compareImages(file: a))
        // Both blobs' sizes are checked before they are read.
        #expect(launch.counter.count("blobSize") == 2)
        let changed = try #require(review.imageComparison)
        #expect(changed.file == a && changed.path == "a.png")
        let before = try #require(changed.old.picture), after = try #require(changed.new.picture)
        #expect(before.pixelWidth == 4 && before.pixelHeight == 3 && before.formatName == "PNG")
        #expect(after.pixelWidth == 6 && after.pixelHeight == 5)

        await review.handle(.compareImages(file: gone))
        let deleted = try #require(review.imageComparison)
        #expect(deleted.old.picture?.pixelWidth == 2)
        guard case .absent = deleted.new else { Issue.record("a deleted image has a new version"); return }

        await review.handle(.compareImages(file: new))
        let added = try #require(review.imageComparison)
        guard case .absent = added.old else { Issue.record("an added image has an old version"); return }
        #expect(added.new.picture?.typeIdentifier == UTType.webP.identifier)

        // A text file with an image name opens nothing.
        review.imageComparison = nil
        await review.handle(.compareImages(file: text))
        #expect(review.imageComparison == nil)
    }
}
