import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// A child process started with `posix_spawn`, independent of Foundation's `Process`.
///
/// Why not `Process`: on Linux its readability handlers and exit notifications are unreliable
/// under load (lost tail output, missed exits), and neither platform lets us put the child in
/// its own process group, which we need to kill helpers such as an alias's `sh -c` together
/// with git. Here each child gets:
/// - its own process group (`kill(-pid, …)` reaches every descendant that stays in it);
/// - stdin from `/dev/null` or a pipe, stdout and stderr on pipes;
/// - no other inherited descriptors (all our pipe ends are close-on-exec);
/// - default SIGPIPE handling, although the parent ignores SIGPIPE.
/// One thread blocks in `waitpid` for this child only; reader threads block in `read`.
struct SpawnedChild: Sendable {
    let pid: pid_t
    let stdout: Int32
    let stderr: Int32
    let stdin: Int32?   // write end, when stdin is a pipe

    enum StdinMode { case devNull, pipe }

    static func spawn(_ executable: String, arguments: [String], environment: [String: String],
                      stdin mode: StdinMode) throws -> SpawnedChild {
        func makePipe() throws -> (r: Int32, w: Int32) {
            var fds: [Int32] = [-1, -1]
            guard pipe(&fds) == 0 else { throw posixError("pipe") }
            for fd in fds { _ = fcntl(fd, F_SETFD, FD_CLOEXEC) }
            return (fds[0], fds[1])
        }
        let out = try makePipe()
        let err = try makePipe()
        let inp: (r: Int32, w: Int32)? = mode == .pipe ? try makePipe() : nil
        var parentEnds = [out.r, err.r]
        if let inp { parentEnds.append(inp.w) }
        let childEnds = [out.w, err.w] + (inp.map { [$0.r] } ?? [])
        defer { for fd in childEnds { close(fd) } }

        #if canImport(Darwin)
        var actions: posix_spawn_file_actions_t? = nil
        var attr: posix_spawnattr_t? = nil
        #else
        var actions = posix_spawn_file_actions_t()
        var attr = posix_spawnattr_t()
        #endif
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }

        if let inp {
            posix_spawn_file_actions_adddup2(&actions, inp.r, 0)
        } else {
            posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        }
        posix_spawn_file_actions_adddup2(&actions, out.w, 1)   // dup2 clears close-on-exec
        posix_spawn_file_actions_adddup2(&actions, err.w, 2)

        var defaults = sigset_t()
        sigemptyset(&defaults)
        sigaddset(&defaults, SIGPIPE)
        posix_spawnattr_setsigdefault(&attr, &defaults)
        var noMask = sigset_t()
        sigemptyset(&noMask)
        posix_spawnattr_setsigmask(&attr, &noMask)
        posix_spawnattr_setpgroup(&attr, 0)
        var flags = Int32(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK)
        #if canImport(Darwin)
        flags |= Int32(POSIX_SPAWN_CLOEXEC_DEFAULT)   // belt and braces: inherit only 0, 1 and 2
        #endif
        posix_spawnattr_setflags(&attr, Int16(flags))

        let argv = ([executable] + arguments).map { strdup($0) } + [nil]
        let envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { for p in argv + envp { free(p) } }

        var pid: pid_t = 0
        let rc = posix_spawn(&pid, executable, &actions, &attr, argv, envp)
        guard rc == 0 else {
            for fd in parentEnds { close(fd) }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(rc),
                          userInfo: [NSLocalizedDescriptionKey: "posix_spawn: \(String(cString: strerror(rc)))"])
        }
        return SpawnedChild(pid: pid, stdout: out.r, stderr: err.r, stdin: inp?.w)
    }

    /// Blocks until the child exits; returns the exit status, or 128 + signal number.
    static func wait(_ pid: pid_t) -> Int32 {
        var status: Int32 = 0
        while true {
            let r = waitpid(pid, &status, 0)
            if r == pid { break }
            if r == -1 && errno == EINTR { continue }
            return -1   // ECHILD: someone else reaped it; the status is unknown
        }
        let sig = status & 0x7f
        return sig == 0 ? (status >> 8) & 0xff : 128 + sig
    }

    /// Reads `fd` until EOF on a dedicated thread, calling `onChunk` for each read, then `onEOF`.
    /// Closes `fd` when done.
    static func drain(_ fd: Int32, name: String, onChunk: @escaping @Sendable (Data) -> Void,
                      onEOF: @escaping @Sendable () -> Void) {
        let t = Thread {
            let size = 64 * 1024
            let buf = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16)
            defer { buf.deallocate(); close(fd); onEOF() }
            while true {
                let n = read(fd, buf, size)
                if n > 0 { onChunk(Data(bytes: buf, count: n)); continue }
                if n == -1 && errno == EINTR { continue }
                return
            }
        }
        t.name = name
        t.stackSize = 256 * 1024
        t.start()
    }

    static func posixError(_ what: String) -> NSError {
        let e = errno
        return NSError(domain: NSPOSIXErrorDomain, code: Int(e),
                       userInfo: [NSLocalizedDescriptionKey: "\(what): \(String(cString: strerror(e)))"])
    }
}

/// Runs a program to completion on the calling thread, without Foundation's `Process`
/// (whose `waitUntilExit` can stall on threads without a run loop). For short, synchronous
/// helpers: locating git, test fixtures. `cwd` is applied with `git -C`-style arguments by
/// the caller; this function does not change directories.
public enum BlockingProcess {
    public static func run(_ executable: String, _ arguments: [String],
                           environment: [String: String]) throws -> (status: Int32, stdout: Data, stderr: Data) {
        let child = try SpawnedChild.spawn(executable, arguments: arguments, environment: environment, stdin: .devNull)
        let errBox = DataBox()
        let errDone = DispatchSemaphore(value: 0)
        SpawnedChild.drain(child.stderr, name: "exec-stderr-\(child.pid)",
                           onChunk: { errBox.append($0) }, onEOF: { errDone.signal() })
        var out = Data()
        let size = 64 * 1024
        let buf = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16)
        defer { buf.deallocate() }
        while true {
            let n = read(child.stdout, buf, size)
            if n > 0 { out.append(Data(bytes: buf, count: n)); continue }
            if n == -1 && errno == EINTR { continue }
            break
        }
        close(child.stdout)
        let status = SpawnedChild.wait(child.pid)
        errDone.wait()
        return (status, out, errBox.data)
    }
}

final class DataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = Data()
    func append(_ d: Data) { lock.withLock { storage.append(d) } }
    var data: Data { lock.withLock { storage } }
}
