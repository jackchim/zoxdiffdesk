import Diagnostics
import Foundation

/// Runs git with a hardened, fixed set of options (design plan §9.2 and appendix A.3).
///
/// - Every call gets `globalArgs`: no colour, no path quoting of non-ASCII, no hooks, no
///   fsmonitor command, no network transport of any kind.
/// - The environment is an allow-list, plus variables that stop prompts, optional locks,
///   lazy fetches and pagers.
/// - stdout is streamed in chunks; stderr is drained continuously so a chatty git can never
///   block on a full pipe; the stream ends only after both "process exited" and "stdout closed".
/// - Cancelling the consumer, or an idle timeout, terminates git's whole process group.
public struct ProcessRunner: Sendable {
    public let git: URL
    public let repo: URL
    /// Extra `-c` overrides for this repository: safe-mode filter neutralisation
    /// (`RepositoryTrust`) and the per-session `safe.directory`.
    public var configOverrides: [String]
    /// A read that produces no output for this long is killed (`GitError.timedOut`).
    public var idleTimeout: Duration?

    public init(git: URL, repo: URL, configOverrides: [String] = [], idleTimeout: Duration? = .seconds(30)) {
        self.git = git; self.repo = repo; self.configOverrides = configOverrides; self.idleTimeout = idleTimeout
    }

    /// Applied to every invocation.
    public static let globalArgs = [
        "-c", "color.ui=never",
        "-c", "core.quotePath=false",
        "-c", "core.hooksPath=/dev/null",      // never run hooks
        "-c", "core.fsmonitor=false",          // never run a repository-configured fsmonitor command
        "-c", "protocol.allow=never",          // no transport at all, including partial-clone lazy fetch
        "-c", "diff.suppressBlankEmpty=false", // keep the " " prefix on empty context lines
    ]

    /// Allow-listed environment for git child processes.
    public static func sanitizedEnvironment(_ base: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        var e = base.filter { ["PATH", "HOME", "LANG", "TMPDIR", "USER"].contains($0.key) }
        if e["PATH"] == nil { e["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin" }
        e["GIT_TERMINAL_PROMPT"] = "0"
        e["GIT_OPTIONAL_LOCKS"] = "0"
        e["GIT_NO_LAZY_FETCH"] = "1"    // git 2.44+; older versions rely on protocol.allow=never
        e["GIT_PAGER"] = "cat"
        e["LC_ALL"] = "C"
        return e
    }

    /// Writing to a pipe whose reader has exited must fail with EPIPE, not kill the app.
    private static let sigpipeIgnored: Void = { _ = signal(SIGPIPE, SIG_IGN) }()

    public func arguments(_ args: [String]) -> [String] { Self.globalArgs + configOverrides + args }

    public enum Input: Sendable {
        case none
        case data(Data)
        /// Keep stdin open for interactive protocols such as `cat-file --batch`.
        case pipe
    }

    /// Starts git. The returned handle exposes the stdout stream, the pid and stdin.
    ///
    /// git runs with `-C <repo>` in its own process group (see `SpawnedChild`).
    public func start(_ args: [String], input: Input = .none) -> GitProcess {
        _ = Self.sigpipeIgnored
        let (stream, continuation) = AsyncThrowingStream<Data, any Error>.makeStream(bufferingPolicy: .unbounded)
        let state = RunState(continuation, arguments: args)
        let fullArgs = ["-C", repo.path] + arguments(args)
        let stdinMode: SpawnedChild.StdinMode
        if case .none = input { stdinMode = .devNull } else { stdinMode = .pipe }
        let child: SpawnedChild
        do {
            child = try SpawnedChild.spawn(git.path, arguments: fullArgs, environment: Self.sanitizedEnvironment(),
                                           stdin: stdinMode)
        } catch {
            continuation.finish(throwing: GitError.launchFailed("\(git.path): \(error.localizedDescription)"))
            return GitProcess(pid: 0, stdin: nil, stdout: stream, state: state)
        }
        let stdinHandle = child.stdin.map { FileHandle(fileDescriptor: $0, closeOnDealloc: true) }
        let handle = GitProcess(pid: child.pid, stdin: stdinHandle, stdout: stream, state: state)

        SpawnedChild.drain(child.stdout, name: "git-stdout-\(child.pid)",
                           onChunk: { state.touch(); continuation.yield($0) },
                           onEOF: { state.stdoutClosed() })
        // Drain stderr continuously: reading it only after exit can deadlock a git that fills the pipe.
        SpawnedChild.drain(child.stderr, name: "git-stderr-\(child.pid)",
                           onChunk: { state.appendStderr($0) }, onEOF: { state.stderrClosed() })
        let pid = child.pid
        let waiter = Thread {
            let status = SpawnedChild.wait(pid)
            handle.didExit()
            state.exited(status)
        }
        waiter.name = "git-wait-\(pid)"
        waiter.stackSize = 128 * 1024
        waiter.start()

        // Only a consumer that stops early kills git.
        continuation.onTermination = { @Sendable reason in
            if case .cancelled = reason { handle.terminate() }
        }
        if case .data(let d) = input, let w = stdinHandle {
            let writer = Thread {
                try? w.write(contentsOf: d)
                try? w.close()
            }
            writer.start()
        }
        if let t = idleTimeout, case .none = input { handle.startWatchdog(t) }
        return handle
    }

    /// Streams stdout in chunks.
    public func stream(_ args: [String]) -> AsyncThrowingStream<Data, any Error> {
        start(args).stdout
    }

    /// Runs to completion and returns stdout. Throws a classified `GitError` on non-zero exit.
    public func run(_ args: [String], input: Input = .none) async throws -> Data {
        var data = Data()
        for try await chunk in start(args, input: input).stdout { data.append(chunk) }
        return data
    }

    /// Like `run`, but returns the exit status instead of throwing on non-zero exit
    /// (for commands such as `git config --get-regexp`, which exit 1 for "nothing found").
    public func runStatus(_ args: [String]) async throws -> (status: Int32, stdout: Data, stderr: String) {
        let h = start(args)
        var data = Data()
        do {
            for try await chunk in h.stdout { data.append(chunk) }
            return (0, data, h.state.stderrText)
        } catch GitError.failed(let s, let e, _) {
            return (s, data, e)
        }
    }
}

/// A running git process.
public final class GitProcess: @unchecked Sendable {
    private let stdinHandle: FileHandle?
    public let stdout: AsyncThrowingStream<Data, any Error>
    let state: RunState
    private let lock = NSLock()
    /// Process id (also the process group id), or 0 if git could not be launched.
    public let pid: Int32
    private var exited = false

    init(pid: Int32, stdin: FileHandle?, stdout: AsyncThrowingStream<Data, any Error>, state: RunState) {
        self.pid = pid; self.stdinHandle = stdin; self.stdout = stdout; self.state = state
    }

    func didExit() { lock.withLock { exited = true } }

    /// True from launch until git has exited and been reaped.
    public var isRunning: Bool { lock.withLock { pid > 0 && !exited } }

    /// Sends SIGTERM to git's whole process group, then SIGKILL if it is still alive two
    /// seconds later. Safe to call from any thread, any number of times.
    public func terminate() {
        guard send(SIGTERM) else { return }
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [self] in _ = send(SIGKILL) }
    }

    private func send(_ sig: Int32) -> Bool {
        lock.withLock {
            guard pid > 0 && !exited else { return false }
            _ = kill(-pid, sig)   // the group: git plus helpers it started (alias shells, ...)
            _ = kill(pid, sig)
            return true
        }
    }

    /// Writes to stdin (only for `Input.pipe`).
    public func write(_ data: Data) throws { try stdinHandle?.write(contentsOf: data) }
    public func closeStdin() { try? stdinHandle?.close() }

    func startWatchdog(_ timeout: Duration) {
        let seconds = Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18
        let timer = DispatchSource.makeTimerSource(queue: .global())
        let interval = max(0.05, min(1.0, seconds / 4))
        timer.schedule(deadline: .now() + interval, repeating: interval)
        timer.setEventHandler { [weak self] in
            guard let self else { timer.cancel(); return }
            if self.state.isFinished { timer.cancel(); return }
            if self.state.secondsSinceActivity > seconds {
                self.state.markTimedOut(Int(seconds.rounded(.up)))
                self.terminate()
                timer.cancel()
            }
        }
        timer.resume()
    }
}

/// Joins "process exited" and "stdout closed"; whichever happens second finishes the stream,
/// so no trailing output is lost.
final class RunState: @unchecked Sendable {
    private let lock = NSLock()
    private let continuation: AsyncThrowingStream<Data, any Error>.Continuation
    private let arguments: [String]
    private let started = DispatchTime.now()
    private var stderr = Data()
    private var status: Int32?
    private var closed = false
    private var stderrDone = false
    private var finished = false
    private var timedOut: Int?
    private var lastActivity = DispatchTime.now()

    init(_ c: AsyncThrowingStream<Data, any Error>.Continuation, arguments: [String]) {
        continuation = c; self.arguments = arguments
    }

    func appendStderr(_ d: Data) { lock.withLock { stderr.append(d); lastActivity = .now() } }
    func touch() { lock.withLock { lastActivity = .now() } }
    func stdoutClosed() { lock.withLock { closed = true; finishIfDone() } }
    /// The error is classified from stderr, so wait for its last bytes too.
    func stderrClosed() { lock.withLock { stderrDone = true; finishIfDone() } }
    func exited(_ s: Int32) { lock.withLock { status = s; finishIfDone() } }
    /// A timeout finishes the stream at once; the process group is being killed meanwhile.
    func markTimedOut(_ s: Int) { lock.withLock { timedOut = s; finishIfDone() } }

    var isFinished: Bool { lock.withLock { finished } }
    var stderrText: String { lock.withLock { String(decoding: stderr, as: UTF8.self) } }
    var secondsSinceActivity: Double {
        lock.withLock { Double(DispatchTime.now().uptimeNanoseconds - lastActivity.uptimeNanoseconds) / 1e9 }
    }

    private func finishIfDone() {   // caller holds the lock
        guard !finished else { return }
        if let t = timedOut {
            finished = true
            let e = GitError.timedOut(seconds: t)
            log(e)
            continuation.finish(throwing: e)
            return
        }
        guard let s = status, closed, stderrDone else { return }
        finished = true
        if s == 0 {
            log(nil)
            continuation.finish()
        } else {
            let msg = String(decoding: stderr, as: UTF8.self)
            let e = GitError.classify(status: s, stderr: msg, arguments: arguments)
            log(e, status: s)
            continuation.finish(throwing: e)
        }
    }

    /// §10b category `git`: the subcommand, time, exit status and error code; never paths,
    /// other arguments or output.
    private func log(_ error: GitError?, status: Int32 = 0) {
        let ms = Double(DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1e6
        let text = "\(Self.subcommand(arguments)) \(String(format: "%.1f", ms)) ms exit=\(status)"
        if let error { AppLog.error(.git, code: error.code, text) } else { AppLog.info(.git, text) }
    }

    /// The first argument that names a git subcommand, or "?".
    static func subcommand(_ args: [String]) -> String {
        let allowed = Set("abcdefghijklmnopqrstuvwxyz-")
        return args.first { a in !a.isEmpty && !a.hasPrefix("-") && a.allSatisfy(allowed.contains) && !a.contains("=") } ?? "?"
    }
}
