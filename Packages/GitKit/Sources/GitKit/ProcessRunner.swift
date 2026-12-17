import Foundation

/// Runs git with a hardened, fixed set of options (design plan §9.2 and appendix A.3).
///
/// - Every call gets `globalArgs`: no colour, no path quoting of non-ASCII, no hooks, no
///   fsmonitor command, no network transport of any kind.
/// - The environment is an allow-list, plus variables that stop prompts, optional locks,
///   lazy fetches and pagers.
/// - stdout is streamed in chunks; stderr is drained continuously so a chatty git can never
///   block on a full pipe; the stream ends only after both "process exited" and "stdout closed".
/// - Cancelling the consumer terminates the child process.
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
    public func start(_ args: [String], input: Input = .none) -> GitProcess {
        _ = Self.sigpipeIgnored
        let (stream, continuation) = AsyncThrowingStream<Data, any Error>.makeStream(bufferingPolicy: .unbounded)
        let p = Process()
        p.executableURL = git
        p.currentDirectoryURL = repo
        let fullArgs = arguments(args)
        p.arguments = fullArgs
        p.environment = Self.sanitizedEnvironment()
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        var inPipe: Pipe?
        switch input {
        case .none: p.standardInput = FileHandle.nullDevice
        case .data, .pipe: let ip = Pipe(); p.standardInput = ip; inPipe = ip
        }

        let state = RunState(continuation, arguments: args)
        let handle = GitProcess(process: p, stdin: inPipe?.fileHandleForWriting, stdout: stream, state: state)

        out.fileHandleForReading.readabilityHandler = { h in
            let chunk = h.availableData
            if chunk.isEmpty { h.readabilityHandler = nil; state.stdoutClosed() }
            else { state.touch(); continuation.yield(chunk) }
        }
        // Drain stderr continuously: reading it only after exit can deadlock a git that fills the pipe.
        err.fileHandleForReading.readabilityHandler = { h in
            let chunk = h.availableData
            if chunk.isEmpty { h.readabilityHandler = nil } else { state.appendStderr(chunk) }
        }
        p.terminationHandler = { proc in
            let status = proc.terminationStatus
            handle.didExit()
            state.exited(status)
        }
        // Only a consumer that stops early kills git. Normal completion must not call back into
        // Process: the stream can finish from inside its termination handler.
        continuation.onTermination = { @Sendable reason in
            if case .cancelled = reason { handle.terminate() }
        }

        do {
            try p.run()
        } catch {
            out.fileHandleForReading.readabilityHandler = nil
            err.fileHandleForReading.readabilityHandler = nil
            continuation.finish(throwing: GitError.launchFailed("\(git.path): \(error)"))
            return handle
        }
        handle.didLaunch(pid: p.processIdentifier)
        if case .data(let d) = input, let w = inPipe?.fileHandleForWriting {
            DispatchQueue.global().async {
                try? w.write(contentsOf: d)
                try? w.close()
            }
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
    private let process: Process
    private let stdinHandle: FileHandle?
    public let stdout: AsyncThrowingStream<Data, any Error>
    let state: RunState
    private let lock = NSLock()
    private var launchedPid: Int32 = 0
    private var exited = false

    init(process: Process, stdin: FileHandle?, stdout: AsyncThrowingStream<Data, any Error>, state: RunState) {
        self.process = process; self.stdinHandle = stdin; self.stdout = stdout; self.state = state
    }

    func didLaunch(pid: Int32) { lock.withLock { launchedPid = pid } }
    func didExit() { lock.withLock { exited = true } }

    /// Process id, or 0 if git could not be launched.
    public var pid: Int32 { lock.withLock { launchedPid } }
    /// True from launch until the termination handler has run.
    public var isRunning: Bool { lock.withLock { launchedPid > 0 && !exited } }

    /// Sends SIGTERM if the process is still running. Uses the pid directly so it is safe to
    /// call from any thread, including while `Process` is delivering its termination handler.
    public func terminate() {
        lock.withLock {
            if launchedPid > 0 && !exited { _ = kill(launchedPid, SIGTERM) }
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
    private var stderr = Data()
    private var status: Int32?
    private var closed = false
    private var finished = false
    private var timedOut: Int?
    private var lastActivity = DispatchTime.now()

    init(_ c: AsyncThrowingStream<Data, any Error>.Continuation, arguments: [String]) {
        continuation = c; self.arguments = arguments
    }

    func appendStderr(_ d: Data) { lock.withLock { stderr.append(d); lastActivity = .now() } }
    func touch() { lock.withLock { lastActivity = .now() } }
    func stdoutClosed() { lock.withLock { closed = true; finishIfDone() } }
    func exited(_ s: Int32) { lock.withLock { status = s; finishIfDone() } }
    func markTimedOut(_ s: Int) { lock.withLock { timedOut = s } }

    var isFinished: Bool { lock.withLock { finished } }
    var stderrText: String { lock.withLock { String(decoding: stderr, as: UTF8.self) } }
    var secondsSinceActivity: Double {
        lock.withLock { Double(DispatchTime.now().uptimeNanoseconds - lastActivity.uptimeNanoseconds) / 1e9 }
    }

    private func finishIfDone() {   // caller holds the lock
        // After a timeout kill, a grandchild may still hold stdout open; exiting is enough then.
        guard !finished, let s = status, closed || timedOut != nil else { return }
        finished = true
        if let t = timedOut {
            continuation.finish(throwing: GitError.timedOut(seconds: t))
        } else if s == 0 {
            continuation.finish()
        } else {
            let msg = String(decoding: stderr, as: UTF8.self)
            continuation.finish(throwing: GitError.classify(status: s, stderr: msg, arguments: arguments))
        }
    }
}
