import Foundation

// 1.1-01 and 1.1-02 (US-19): files whose patch text stands for something else. A Git LFS
// pointer stands for an object kept outside the repository; a gitlink stands for a commit of a
// submodule. Both are shown as a summary row instead of their few lines of text.

/// A Git LFS pointer file (the `version`, `oid` and `size` lines of the LFS spec v1).
public struct LFSPointer: Hashable, Sendable {
    /// The object's SHA-256, as 64 lower-case hex digits (without the `sha256:` prefix).
    public var oid: String
    /// The object's size in bytes.
    public var size: Int64

    public init(oid: String, size: Int64) { self.oid = oid; self.size = size }

    /// The `version` values the LFS spec says a pointer may carry.
    static let versions: Set<String> = ["https://git-lfs.github.com/spec/v1", "https://hawser.github.com/spec/v1"]

    /// Parses the lines of a whole file (without their newlines). Returns nil unless the lines
    /// are exactly a pointer: `version` first, then keys in sorted order, `oid sha256:<64 hex>`
    /// and `size <digits>` present, optional `ext-N-name` lines, and under 1,024 bytes in all.
    public static func parse(lines: [ArraySlice<UInt8>]) -> LFSPointer? {
        guard (3...16).contains(lines.count),
              lines.reduce(0, { $0 + $1.count + 1 }) < 1024 else { return nil }
        var oid: String?, size: Int64?
        var previousKey: String?
        for (i, line) in lines.enumerated() {
            guard let space = line.firstIndex(of: 0x20) else { return nil }
            let key = String(decoding: line[line.startIndex..<space], as: UTF8.self)
            let value = String(decoding: line[(space + 1)...], as: UTF8.self)
            if i == 0 {
                guard key == "version", versions.contains(value) else { return nil }
                continue
            }
            guard !key.isEmpty, key.utf8.allSatisfy(Self.isKeyByte) else { return nil }
            if let p = previousKey, p >= key { return nil }
            previousKey = key
            switch key {
            case "oid":
                guard value.hasPrefix("sha256:") else { return nil }
                let hex = value.dropFirst(7)
                guard hex.utf8.count == 64,
                      hex.utf8.allSatisfy({ ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) })
                else { return nil }
                oid = String(hex)
            case "size":
                guard !value.isEmpty, value.utf8.count <= 18,
                      value.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }),
                      let n = Int64(value) else { return nil }
                size = n
            default:
                guard key.hasPrefix("ext-") else { return nil }
            }
        }
        guard let oid, let size else { return nil }
        return LFSPointer(oid: oid, size: size)
    }

    private static func isKeyByte(_ b: UInt8) -> Bool {
        (b >= 0x61 && b <= 0x7A) || (b >= 0x30 && b <= 0x39) || b == 0x2E || b == 0x2D
    }
}

/// A change of a submodule's recorded commit (a gitlink, mode 160000).
public struct SubmoduleChange: Hashable, Sendable {
    /// The commit recorded before; nil when the submodule was added.
    public var old: ObjectID?
    /// The commit recorded after; nil when the submodule was removed.
    public var new: ObjectID?
    /// The working tree of the submodule has changes of its own (`-dirty` in a working-tree diff).
    public var dirty: Bool
    /// The commits between `old` and `new`, when the submodule's history could be read.
    public var log: SubmoduleLog?

    public init(old: ObjectID?, new: ObjectID?, dirty: Bool = false, log: SubmoduleLog? = nil) {
        self.old = old; self.new = new; self.dirty = dirty; self.log = log
    }
}

/// One commit of a submodule's history, for the change summary.
public struct SubmoduleCommit: Hashable, Sendable {
    /// The commit.
    public var oid: ObjectID
    /// Its subject line.
    public var subject: String
    public init(oid: ObjectID, subject: String) { self.oid = oid; self.subject = subject }
}

/// What the submodule's own history says about a change, read from its checkout.
public enum SubmoduleLog: Hashable, Sendable {
    /// Commits reachable from the new commit only (`added`) and from the old one only
    /// (`removed`, a rewind), newest first; `truncated` when there were more than were read.
    case commits(added: [SubmoduleCommit], removed: [SubmoduleCommit], truncated: Bool)
    /// The submodule is not checked out here, so its history cannot be read.
    case notCheckedOut
    /// The checkout does not have one of the two commits (it was not fetched).
    case missingCommits
}

extension FileDiff {
    /// Whether either side of the raw record is a gitlink.
    var isGitlink: Bool {
        guard let raw else {
            return headerLines.contains { $0.count >= 6 && Array($0.suffix(6)) == Array("160000".utf8) }
        }
        return raw.oldMode == "160000" || raw.newMode == "160000"
    }

    /// The submodule change this file records, or nil when it is not a gitlink. The commits come
    /// from the "Subproject commit" lines when there are any (a working-tree diff has no object
    /// name for the new side in its raw record), otherwise from the raw record.
    public var submoduleChange: SubmoduleChange? {
        guard isGitlink, deferred == nil else { return nil }
        var old: ObjectID?, new: ObjectID?, dirty = false, sawLine = false
        let prefix = Array("Subproject commit ".utf8)
        for hunk in hunks {
            for line in hunk.lines {
                var text = text(of: line)
                guard text.starts(with: prefix) else { return nil }
                text = text.dropFirst(prefix.count)
                let isDirty = text.count > 6 && Array(text.suffix(6)) == Array("-dirty".utf8)
                if isDirty { text = text.dropLast(6) }
                guard let oid = ObjectID(hex: String(decoding: text, as: UTF8.self)) else { return nil }
                sawLine = true
                switch line.kind {
                case .deletion: old = oid
                case .addition: new = oid; dirty = dirty || isDirty
                case .context: old = oid; new = oid; dirty = dirty || isDirty
                }
            }
        }
        if !sawLine, let raw {
            if raw.oldMode == "160000" { old = ObjectID(hex: raw.oldOID).flatMap { $0.isZero ? nil : $0 } }
            if raw.newMode == "160000" { new = ObjectID(hex: raw.newOID).flatMap { $0.isZero ? nil : $0 } }
        }
        guard old != nil || new != nil else { return nil }
        return SubmoduleChange(old: old, new: new, dirty: dirty)
    }

    /// The LFS pointers on each side when every side present is a pointer file (an added
    /// pointer, a removed one, or one object replaced by another); nil otherwise, including a
    /// file moved into or out of LFS, which shows as an ordinary diff.
    public var lfsPointers: (old: LFSPointer?, new: LFSPointer?)? {
        guard !isBinary, deferred == nil, !isGitlink, hunks.count == 1, let hunk = hunks.first else { return nil }
        if let raw {
            let regular: Set<String> = ["000000", "100644", "100755"]
            guard regular.contains(raw.oldMode), regular.contains(raw.newMode) else { return nil }
        }
        var oldLines: [ArraySlice<UInt8>] = [], newLines: [ArraySlice<UInt8>] = []
        for line in hunk.lines {
            switch line.kind {
            case .context: oldLines.append(text(of: line)); newLines.append(text(of: line))
            case .deletion: oldLines.append(text(of: line))
            case .addition: newLines.append(text(of: line))
            }
        }
        let hasOld = hunk.oldCount > 0, hasNew = hunk.newCount > 0
        // The hunk must start at the first line of each side it has, so it is the whole file.
        guard hasOld || hasNew, !hasOld || hunk.oldStart == 1, !hasNew || hunk.newStart == 1 else { return nil }
        var old: LFSPointer?, new: LFSPointer?
        if hasOld { guard let p = LFSPointer.parse(lines: oldLines) else { return nil }; old = p }
        if hasNew { guard let p = LFSPointer.parse(lines: newLines) else { return nil }; new = p }
        return (old, new)
    }
}
