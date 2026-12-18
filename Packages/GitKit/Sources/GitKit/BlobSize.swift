import DiffCore
import Foundation

/// Blob sizes without reading the blob (1.1-07), so a caller can refuse a large image before
/// it is loaded. A separate protocol, so contract C1 stays as it is.
public protocol BlobSizeGitBackend: GitBackend {
    /// The size in bytes of the blob `oid`.
    /// - Throws: `GitError` when the object does not exist or is not readable.
    func blobSize(_ oid: ObjectID) async throws -> Int
}

extension CLIGitBackend: BlobSizeGitBackend {
    public func blobSize(_ oid: ObjectID) async throws -> Int {
        let text = String(decoding: try await runner.run(["cat-file", "-s", oid.hex]), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let size = Int(text), size >= 0 else { throw GitError.badOutput("cat-file -s: \(text)") }
        return size
    }
}

extension FakeGitBackend: BlobSizeGitBackend {
    public func blobSize(_ oid: ObjectID) async throws -> Int {
        try await blob(oid).count
    }
}
