import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// Long-lived `git cat-file --batch` processes (M1-06, design plan §4.4). One process answers
/// many blob reads, so reading a file costs a pipe round trip instead of a process launch.
///
/// Each process serves one request at a time on its own queue; the pool spreads concurrent
/// reads over its processes and replaces a process that died.
public final class CatFilePool: @unchecked Sendable {
    private let runner: ProcessRunner
    private let lock = NSLock()
    private var processes: [CatFileProcess?]
    private var next = 0
    private var closed = false

    public init(runner: ProcessRunner, size: Int = 2) {
        self.runner = runner
        processes = Array(repeating: nil, count: max(1, size))
    }

    deinit { close() }

    /// Reads a blob. Missing objects throw `GitError.missingObject` (contract C1).
    public func blob(_ oid: ObjectID) async throws -> Data {
        for attempt in 0..<2 {
            let p = try pick()
            do {
                return try await p.read(oid)
            } catch CatFileProcess.Failure.died where attempt == 0 {
                continue   // the process exited under us; retry once on a fresh one
            } catch CatFileProcess.Failure.died {
                throw GitError.badOutput("cat-file --batch exited")
            }
        }
        throw GitError.badOutput("cat-file --batch exited")
    }

    /// Stops every process. Later reads throw.
    public func close() {
        let ps: [CatFileProcess] = lock.withLock {
            closed = true
            let live = processes.compactMap { $0 }
            processes = processes.map { _ in nil }
            return live
        }
        for p in ps { p.close() }
    }

    /// Number of live processes (for tests).
    var liveCount: Int { lock.withLock { processes.compactMap { $0 }.filter { !$0.isDead }.count } }

    private func pick() throws -> CatFileProcess {
        try lock.withLock {
            guard !closed else { throw GitError.badOutput("cat-file pool closed") }
            let i = next % processes.count
            next &+= 1
            if let p = processes[i], !p.isDead { return p }
            processes[i]?.close()
            let p = try CatFileProcess(runner: runner, index: i)
            processes[i] = p
            return p
        }
    }
}

/// One `git cat-file --batch` child. Requests run serially on a private queue with blocking
/// pipe I/O, so the cooperative thread pool is never blocked.
final class CatFileProcess: @unchecked Sendable {
    enum Failure: Error { case died }

    private let queue: DispatchQueue
    private let pid: pid_t
    private let input: Int32
    private let output: Int32
    private var buffer = [UInt8]()
    private var head = 0
    private let lock = NSLock()
    private var dead = false
    private var closedFDs = false

    private static let sigpipeIgnored: Void = { _ = signal(SIGPIPE, SIG_IGN) }()

    init(runner: ProcessRunner, index: Int) throws {
        _ = Self.sigpipeIgnored
        let args = ["-C", runner.repo.path] + runner.arguments(["cat-file", "--batch"])
        let child: SpawnedChild
        do {
            child = try SpawnedChild.spawn(runner.git.path, arguments: args,
                                           environment: ProcessRunner.sanitizedEnvironment(), stdin: .pipe)
        } catch {
            throw GitError.launchFailed("\(runner.git.path): \(error.localizedDescription)")
        }
        guard let stdin = child.stdin else { throw GitError.launchFailed("cat-file: no stdin pipe") }
        pid = child.pid
        input = stdin
        output = child.stdout
        queue = DispatchQueue(label: "zdd.cat-file.\(index).\(child.pid)")
        SpawnedChild.drain(child.stderr, name: "cat-file-stderr-\(child.pid)", onChunk: { _ in }, onEOF: {})
        let pid = child.pid
        let reaper = Thread { [weak self] in
            _ = SpawnedChild.wait(pid)
            self?.markDead()
        }
        reaper.name = "cat-file-wait-\(pid)"
        reaper.stackSize = 64 * 1024
        reaper.start()
        buffer.reserveCapacity(64 * 1024)
    }

    // Pending work items hold `self`, so by now the queue is idle.
    deinit { closeFDs() }

    var isDead: Bool { lock.withLock { dead } }
    private func markDead() { lock.withLock { dead = true } }

    func read(_ oid: ObjectID) async throws -> Data {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Data, any Error>) in
            queue.async { c.resume(with: Result { try self.readSync(oid) }) }
        }
    }

    /// Closing stdin makes git exit; the reaper thread collects it.
    func close() {
        queue.async { [self] in closeFDs() }
    }

    private func closeFDs() {
        lock.withLock {
            guard !closedFDs else { return }
            closedFDs = true
            posixClose(input)
            posixClose(output)
        }
    }

    // MARK: Protocol (runs on `queue`)

    private func readSync(_ oid: ObjectID) throws -> Data {
        if lock.withLock({ closedFDs }) { throw Failure.died }
        try writeAll(Array((oid.hex + "\n").utf8))
        let header = try readLine()
        // "<oid> <type> <size>" or "<name> missing" / "<name> ambiguous"
        let parts = header.split(separator: " ")
        if parts.count == 2, parts[1] == "missing" || parts[1] == "ambiguous" {
            throw GitError.missingObject(oid.hex)
        }
        guard parts.count == 3, let size = Int(parts[2]), size >= 0 else {
            markDead()
            throw GitError.badOutput("cat-file header: \(header)")
        }
        let body = try readExactly(size + 1)   // content plus the trailing LF
        guard body.last == 0x0A else { markDead(); throw GitError.badOutput("cat-file: missing terminator") }
        guard parts[1] == "blob" else { throw GitError.badOutput("cat-file: \(oid.hex) is a \(parts[1]), not a blob") }
        return Data(body.dropLast())
    }

    private func writeAll(_ bytes: [UInt8]) throws {
        var off = 0
        while off < bytes.count {
            let n = bytes.withUnsafeBufferPointer { p in posixWrite(input, p.baseAddress! + off, p.count - off) }
            if n < 0 {
                if errno == EINTR { continue }
                markDead(); throw Failure.died
            }
            off += n
        }
    }

    /// Reads more bytes into the buffer; throws when git has exited.
    private func fill() throws {
        if head > 0 && head == buffer.count { buffer.removeAll(keepingCapacity: true); head = 0 }
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let n = chunk.withUnsafeMutableBufferPointer { posixRead(output, $0.baseAddress!, $0.count) }
            if n > 0 { buffer.append(contentsOf: chunk[0..<n]); return }
            if n < 0 && errno == EINTR { continue }
            markDead(); throw Failure.died
        }
    }

    private func readLine() throws -> String {
        while true {
            if let nl = buffer[head...].firstIndex(of: 0x0A) {
                let line = String(decoding: buffer[head..<nl], as: UTF8.self)
                head = nl + 1
                return line
            }
            try fill()
        }
    }

    private func readExactly(_ count: Int) throws -> [UInt8] {
        var out = [UInt8]()
        out.reserveCapacity(count)
        while out.count < count {
            if head == buffer.count { try fill() }
            let take = min(count - out.count, buffer.count - head)
            out.append(contentsOf: buffer[head..<(head + take)])
            head += take
        }
        if head == buffer.count { buffer.removeAll(keepingCapacity: true); head = 0 }
        return out
    }
}

// Top-level wrappers: inside the class, `read`, `write` and `close` name its own methods.
private func posixRead(_ fd: Int32, _ buf: UnsafeMutablePointer<UInt8>, _ n: Int) -> Int { read(fd, buf, n) }
private func posixWrite(_ fd: Int32, _ buf: UnsafePointer<UInt8>, _ n: Int) -> Int { write(fd, buf, n) }
private func posixClose(_ fd: Int32) { _ = close(fd) }
