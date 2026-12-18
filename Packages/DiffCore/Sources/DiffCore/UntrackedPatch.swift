/// An untracked file shown as a new file (M2-01, design plan appendix A.3).
///
/// git has no plumbing command that prints a patch for an untracked file, and `git diff
/// --no-index` reads more user configuration than the plan allows. So the patch is written here,
/// in exactly the shape `git diff-files -p --raw -z --full-index` prints for an added file, and
/// read back with `DiffStreamParser`; the rest of the app sees an ordinary `FileDiff`.
public enum UntrackedPatch {
    /// What kind of entry the path is in the working tree.
    public enum Mode: String, Sendable {
        case regular = "100644"
        case executable = "100755"
        case symlink = "120000"
    }

    /// git's binary test (`buffer_is_binary`): a NUL byte in the first 8000 bytes.
    public static func looksBinary(_ bytes: some Collection<UInt8>) -> Bool {
        bytes.prefix(8000).contains(0)
    }

    /// The `-z --raw -p` bytes for one untracked file.
    /// - Parameters:
    ///   - path: the path relative to the top level, as git lists it.
    ///   - contents: the file's bytes, or a symbolic link's target.
    ///   - binary: whether to show "Binary files … differ" instead of lines (git's NUL test,
    ///     or the `binary` / `-diff` attribute, or a file too large to read).
    ///   - oidLength: 40 for SHA-1 repositories, 64 for SHA-256.
    public static func bytes(path: GitPath, contents: [UInt8], mode: Mode, binary: Bool, oidLength: Int = 40) -> [UInt8] {
        let zero = String(repeating: "0", count: oidLength)
        var out: [UInt8] = []
        out += Array(":000000 \(mode.rawValue) \(zero) \(zero) A".utf8); out.append(0)
        out += path.bytes; out.append(0)
        out.append(0)

        let b = GitQuote.cQuote(Array("b/".utf8) + path.bytes)
        out += Array("diff --git ".utf8) + GitQuote.cQuote(Array("a/".utf8) + path.bytes) + [0x20] + b
        out += Array("\nnew file mode \(mode.rawValue)\nindex \(zero)..\(zero)\n".utf8)
        guard !contents.isEmpty else { return out }
        if binary {
            out += Array("Binary files /dev/null and ".utf8) + b + Array(" differ\n".utf8)
            return out
        }
        out += Array("--- /dev/null\n+++ ".utf8) + b + [0x0A]

        var lines = contents.split(separator: 0x0A, omittingEmptySubsequences: false)
        let endsWithNewline = contents.last == 0x0A
        if endsWithNewline { lines.removeLast() }
        out += Array("@@ -0,0 +\(lines.count == 1 ? "1" : "1,\(lines.count)") @@\n".utf8)
        for line in lines {
            out.append(UInt8(ascii: "+")); out += line; out.append(0x0A)
        }
        if !endsWithNewline { out += Array("\\ No newline at end of file\n".utf8) }
        return out
    }

    /// The parsed `FileDiff` for one untracked file.
    public static func file(path: GitPath, contents: [UInt8], mode: Mode, binary: Bool, oidLength: Int = 40) throws -> FileDiff {
        let result = try DiffStreamParser.parse(bytes(path: path, contents: contents, mode: mode, binary: binary, oidLength: oidLength))
        guard let f = result.files.first else { throw DiffParseError.unexpectedLine("untracked patch produced no file") }
        return f
    }
}
