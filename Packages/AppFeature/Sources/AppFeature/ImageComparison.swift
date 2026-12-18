import DiffCore
import Foundation
import GitKit

/// The two versions of a changed image, for the comparison sheet (1.1-07, US-17b).
public struct ImageComparison: Identifiable, Sendable {
    /// One version of the image.
    public enum Version: Sendable {
        /// Still being read and decoded.
        case loading
        /// This side has no file: the image was added or deleted.
        case absent
        /// Ready to draw.
        case picture(ImageDecoding.Picture)
        /// Not shown, and why.
        case problem(ImageDecoding.Problem)

        /// The decoded picture, if there is one.
        public var picture: ImageDecoding.Picture? {
            if case .picture(let p) = self { p } else { nil }
        }
    }

    /// The file's index in the review.
    public let file: Int
    /// The file's path (the new path for a rename).
    public let path: String
    /// The version before the change.
    public var old: Version
    /// The version after the change.
    public var new: Version

    /// The sheet shows one comparison per file.
    public var id: Int { file }
}

extension CommitReview {
    /// Whether a file is a changed image that can be compared: a binary file with an image
    /// extension. An LFS pointer or a gitlink is not, since its blob is not the image.
    public func isImage(file: Int) -> Bool {
        guard files.indices.contains(file), files[file].isBinary, let raw = files[file].raw,
              raw.oldMode != "160000", raw.newMode != "160000" else { return false }
        return ImageDecoding.isImagePath(raw.newPath.description) || ImageDecoding.isImagePath(raw.oldPath.description)
    }

    /// Opens the comparison sheet for a file and loads both versions off the main thread.
    func compareImages(file: Int) async {
        guard isImage(file: file), let raw = files[file].raw else { return }
        imageComparison = ImageComparison(file: file, path: path(file), old: .loading, new: .loading)
        async let old = imageVersion(raw.oldOID)
        async let new = imageVersion(raw.newOID)
        let (o, n) = await (old, new)
        guard imageComparison?.file == file else { return }
        imageComparison?.old = o
        imageComparison?.new = n
    }

    /// Reads and decodes one blob. The size is checked before the blob is read.
    func imageVersion(_ hex: String) async -> ImageComparison.Version {
        guard let oid = ObjectID(hex: hex), !oid.isZero else { return .absent }
        let backend = repo.backend
        if let sized = backend as? any BlobSizeGitBackend {
            guard let size = try? await sized.blobSize(oid) else { return .problem(.missing) }
            guard size <= ImageDecoding.byteLimit else { return .problem(.tooLarge(bytes: size)) }
        }
        guard let data = try? await backend.blob(oid) else { return .problem(.missing) }
        let result = await Task.detached(priority: .userInitiated) { ImageDecoding.decode(data) }.value
        switch result {
        case .success(let picture): return .picture(picture)
        case .failure(let problem): return .problem(problem)
        }
    }
}
