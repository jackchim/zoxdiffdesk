// M0-07 probe: runs the git commands ZoxDiffDesk needs and prints one line per check.
// Built twice by ci/sandbox-experiment.sh: once ad-hoc signed with the App Sandbox
// entitlement, once without, so the two outputs can be compared.
import Foundation

let args = CommandLine.arguments
guard args.count >= 3 else { print("usage: probe <repo> <git>..."); exit(2) }
let repo = args[1]
let gits = Array(args.dropFirst(2))

func run(_ exe: String, _ a: [String]) -> (Int32, String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: exe)
    p.arguments = a
    var env = ["PATH": "/usr/bin:/bin", "LC_ALL": "C", "GIT_TERMINAL_PROMPT": "0", "GIT_OPTIONAL_LOCKS": "0"]
    if let h = ProcessInfo.processInfo.environment["HOME"] { env["HOME"] = h }
    p.environment = env
    let out = Pipe(); p.standardOutput = out; p.standardError = out
    do { try p.run() } catch { return (-1, "launch failed: \(error)") }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    let text = String(decoding: data, as: UTF8.self).split(separator: "\n").prefix(2).joined(separator: " | ")
    return (p.terminationStatus, text)
}

let home = ProcessInfo.processInfo.environment["HOME"] ?? "?"
print("HOME=\(home)")
print("read repo dir: \(FileManager.default.isReadableFile(atPath: repo + "/.git/HEAD") ? "ok" : "denied")")
let xs = run("/usr/bin/xcode-select", ["-p"])
print("xcode-select -p: status \(xs.0) \(xs.1)")
for git in gits {
    print("== \(git)")
    for (name, a) in [
        ("version", ["--version"]),
        ("log", ["-C", repo, "log", "-1", "--format=%H"]),
        ("diff-tree", ["-C", repo, "diff-tree", "-p", "--raw", "-z", "--no-commit-id", "--root", "HEAD"]),
        ("status", ["-C", repo, "status", "--porcelain=v2"]),
        ("global config", ["config", "--global", "--list"]),
    ] {
        let (s, t) = run(git, a)
        print("\(name): status \(s) \(t.prefix(160))")
    }
}
