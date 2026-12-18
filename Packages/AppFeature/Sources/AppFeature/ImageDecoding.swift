import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Decoding the two versions of a changed image (1.1-07, US-17b). Blob bytes come from the
/// repository and are untrusted, so only seven formats are decoded, sizes are checked before
/// any pixels are, and the picture shown is a downsampled copy, never the full image.
public enum ImageDecoding {
    /// Blobs larger than this are not read.
    public static let byteLimit = 50 << 20
    /// Images with more pixels than this (width × height) are not decoded.
    public static let pixelLimit = 64_000_000
    /// The longest side of the picture shown, in pixels.
    public static let displayLimit = 4096

    /// File name extensions treated as images, lower case.
    public static let extensions: Set<String> = ["png", "jpg", "jpeg", "gif", "heic", "heif", "webp", "tif", "tiff", "bmp"]

    /// The uniform type identifiers ImageIO may decode here. A blob of any other type (PDF,
    /// RAW, PSD, ICNS, JPEG 2000 …) is refused even when its name ends in an image extension.
    public static let allowedTypes: Set<String> = [
        UTType.png.identifier, UTType.jpeg.identifier, UTType.gif.identifier, UTType.heic.identifier,
        UTType.heif.identifier, UTType.webP.identifier, UTType.tiff.identifier, UTType.bmp.identifier,
    ]

    /// Whether a path names an image by its extension.
    public static func isImagePath(_ path: String) -> Bool {
        guard let dot = path.lastIndex(of: "."), path[dot...].count > 1 else { return false }
        let ext = path[path.index(after: dot)...]
        guard !ext.contains("/") else { return false }
        return extensions.contains(ext.lowercased())
    }

    /// Why a version of an image is not shown.
    public enum Problem: Error, Hashable, Sendable {
        /// The blob is over `byteLimit`.
        case tooLarge(bytes: Int)
        /// The image is over `pixelLimit`.
        case tooManyPixels(width: Int, height: Int)
        /// Not one of the seven formats; the type identifier ImageIO saw, if any.
        case unsupported(String?)
        /// The bytes could not be decoded.
        case unreadable
        /// The blob could not be read from the repository.
        case missing
    }

    /// A decoded version of an image, ready to draw.
    public final class Picture: @unchecked Sendable {
        // CGImage is immutable once made, so sharing it between tasks is safe.
        /// The downsampled image.
        public let image: CGImage
        /// The full size of the image, before downsampling.
        public let pixelWidth: Int
        /// The full size of the image, before downsampling.
        public let pixelHeight: Int
        /// The size of the blob.
        public let byteCount: Int
        /// The format's type identifier, such as `public.png`.
        public let typeIdentifier: String
        /// Frames in the file; only the first is shown.
        public let frameCount: Int

        init(image: CGImage, pixelWidth: Int, pixelHeight: Int, byteCount: Int, typeIdentifier: String, frameCount: Int) {
            self.image = image; self.pixelWidth = pixelWidth; self.pixelHeight = pixelHeight
            self.byteCount = byteCount; self.typeIdentifier = typeIdentifier; self.frameCount = frameCount
        }

        /// A short name for the format, such as "PNG".
        public var formatName: String {
            UTType(typeIdentifier)?.preferredFilenameExtension?.uppercased() ?? typeIdentifier
        }
    }

    /// Decodes the first frame of `data`, downsampled so its longest side is at most
    /// `displayLimit`. The limits are parameters only so tests can use small images.
    public static func decode(_ data: Data, byteLimit: Int = byteLimit, pixelLimit: Int = pixelLimit,
                              displayLimit: Int = displayLimit) -> Result<Picture, Problem> {
        guard data.count <= byteLimit else { return .failure(.tooLarge(bytes: data.count)) }
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
            return .failure(.unreadable)
        }
        guard let type = CGImageSourceGetType(source).map({ $0 as String }) else { return .failure(.unreadable) }
        guard allowedTypes.contains(type) else { return .failure(.unsupported(type)) }
        let frames = CGImageSourceGetCount(source)
        guard frames > 0,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, sourceOptions as CFDictionary) as? [CFString: Any],
              let width = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0, height > 0 else { return .failure(.unreadable) }
        let (area, overflow) = width.multipliedReportingOverflow(by: height)
        guard !overflow, area <= pixelLimit else { return .failure(.tooManyPixels(width: width, height: height)) }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(displayLimit, max(width, height)),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            return .failure(.unreadable)
        }
        return .success(Picture(image: image, pixelWidth: width, pixelHeight: height, byteCount: data.count,
                                typeIdentifier: type, frameCount: frames))
    }
}
