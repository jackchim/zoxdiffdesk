import GitKit

/// Identifies a reviewed file the way the design plan's §8 does: the commit pair plus the
/// blob object names, so a "viewed" mark disappears when the file changes.
public struct ReviewKey: Hashable, Codable, Sendable {
    public let parent: String?
    public let commit: String
    public let path: String
    public let oldBlob: String
    public let newBlob: String

    public init(parent: ObjectID?, commit: ObjectID, file: FileDiff) {
        self.parent = parent?.hex
        self.commit = commit.hex
        self.path = (file.newPath ?? file.oldPath)?.description ?? ""
        self.oldBlob = file.raw?.oldOID ?? ""
        self.newBlob = file.raw?.newOID ?? ""
    }
}

/// Placeholder for the SQLite store. The GRDB dependency (decision D5) is added in M1,
/// after the M0-09 gate; M0 only fixes the schema version and the key.
public enum ReviewStoreSchema {
    /// Bumped whenever the on-disk schema changes.
    public static let version = 1
}
