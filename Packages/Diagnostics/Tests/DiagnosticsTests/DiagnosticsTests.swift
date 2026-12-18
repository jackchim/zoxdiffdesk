import Foundation
import Testing
import TestSupport
@testable import Diagnostics

/// M2-24: redaction, the rolling log file, error counts and the report folder.
struct DiagnosticsTests {
    static func tempDir() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("zdd-diag-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    @Test func redactorShortensHomeAndRemovesEmails() {
        let r = Redactor(home: "/Users/ann/", salt: "s")
        #expect(r.redact("open /Users/ann/src/app failed") == "open ~/src/app failed")
        #expect(r.redact("/Users/ann") == "~")
        #expect(r.redact("/Users/anna/x") == "/Users/anna/x")
        #expect(r.redact("by Ann <ann.lee+dev@mail.example.com>, cc bob@x.io") == "by Ann <<email>>, cc <email>")
        #expect(r.redact("a@b and @here and x@localhost") == "a@b and @here and x@localhost")
        #expect(r.redact("中文 ann@例子.com") == "中文 ann@例子.com")   // only ASCII domains are matched
        #expect(r.hashPath("/repo") == r.hashPath("/repo"))
        #expect(r.hashPath("/repo") != r.hashPath("/repo2"))
        #expect(r.hashPath("/repo") != Redactor(home: "/", salt: "other").hashPath("/repo"))
        #expect(!r.hashPath("/Users/ann/secret").contains("secret"))
    }

    @Test func rollingFileKeepsThreeFiles() throws {
        let dir = try Self.tempDir()
        let file = RollingLogFile(directory: dir, maxBytes: 1024, keep: 3)
        for i in 0..<200 { file.append(String(format: "line %03d %@\n", i, String(repeating: "x", count: 40))) }
        let names = file.files.map(\.lastPathComponent)
        #expect(names == ["zdd.2.log", "zdd.1.log", "zdd.log"])
        for url in file.files {
            let size = try #require(try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)
            #expect(size.intValue <= 1024)
        }
        let lines = file.lines()
        #expect(lines.last?.hasPrefix("line 199") == true)
        #expect(lines.count < 200)                               // the oldest were dropped
        let numbers = lines.compactMap { Int($0.dropFirst(5).prefix(3)) }
        #expect(numbers == numbers.sorted())
    }

    @Test func errorCountsCoverTheLastSevenDays() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let lines = [
            RollingLogFile.line(level: .error, category: .git, text: "code=git.timedOut log", date: now),
            RollingLogFile.line(level: .error, category: .git, text: "code=git.timedOut log", date: now.addingTimeInterval(-86_400)),
            RollingLogFile.line(level: .error, category: .store, text: "code=store.full", date: now),
            RollingLogFile.line(level: .error, category: .git, text: "code=git.corrupt", date: now.addingTimeInterval(-8 * 86_400)),
            RollingLogFile.line(level: .notice, category: .store, text: "code=store.backup done", date: now),
        ].map { String($0.dropLast()) }
        let counts = ErrorCounts.count(lines, since: now.addingTimeInterval(-7 * 86_400))
        #expect(counts == ["git.timedOut": 2, "store.full": 1])
    }

    @Test func reportHasNoPersonalDetails() async throws {
        let dir = try Self.tempDir()
        let home = NSHomeDirectory()
        let redactor = Redactor(home: home, salt: "salt")
        let logs = RollingLogFile(directory: dir.appendingPathComponent("Logs"))
        await TestLock.appLog.acquire()
        AppLog.configure(file: logs, redactor: redactor)
        defer {
            AppLog.configure(file: nil, redactor: redactor)
            Task { await TestLock.appLog.release() }
        }
        AppLog.error(.git, code: "git.notARepository", "open \(AppLog.path(home + "/work/secret-project"))")
        AppLog.notice(.store, "backup written to \(home)/Library/x by me@example.org")
        AppLog.info(.watch, "info is not written to the file")

        var input = DiagnosticInput()
        input.appVersion = "0.2"; input.appBuild = "7"; input.model = "Mac14,2"
        input.gitPath = "/usr/bin/git"; input.gitVersion = "2.47.1"
        input.settings = ["gitExecutablePath": home + "/bin/git", "diffContextLines": "3"]
        input.pathSettings = ["gitExecutablePath"]
        input.databaseVersion = "v3"; input.databaseRows = ["comment": 4, "thread": 2]
        input.unifiedLog = "opened \(home)/private by someone@corp.example"
        input.metricPayloads = [Data(#"{"hang":"\#(home)/x"}"#.utf8)]

        let out = dir.appendingPathComponent("Report")
        let files = try DiagnosticReport.write(input, logs: logs, redactor: redactor, to: out)
        #expect(files.map(\.lastPathComponent).contains("error-counts.txt"))
        #expect(files.contains { $0.path.hasSuffix("logs/zdd.log") })
        var all = ""
        for f in files { all += try String(contentsOf: f, encoding: .utf8) }
        #expect(!all.contains(home + "/"))
        #expect(!all.contains("secret-project") && !all.contains("@example") && !all.contains("@corp"))
        #expect(!all.contains("info is not written"))
        #expect(all.contains("git.notARepository: "))
        #expect(all.contains("comment: 4 rows"))
        #expect(all.contains("gitExecutablePath = path#"))
    }
}

/// M3-10: memory-pressure events reach every registered cache.
struct MemoryPressureTests {
    final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var seen: [MemoryPressureLevel] = []
        func add(_ l: MemoryPressureLevel) { lock.lock(); seen.append(l); lock.unlock() }
        var levels: [MemoryPressureLevel] { lock.lock(); defer { lock.unlock() }; return seen }
    }

    @Test func simulatedEventsRunEveryHandler() {
        let monitor = MemoryPressureMonitor()
        let a = Box(), b = Box()
        let ta = monitor.register("a") { a.add($0) }
        let tb = monitor.register("b") { b.add($0) }
        #expect(monitor.handlerNames == ["a", "b"])
        monitor.simulate(.warning)
        monitor.simulate(.critical)
        #expect(a.levels == [.warning, .critical] && b.levels == [.warning, .critical])
        #expect(monitor.handledEvents == [.warning, .critical])
        tb.cancel()
        monitor.simulate(.warning)
        #expect(a.levels.count == 3 && b.levels.count == 2)
        withExtendedLifetime(ta) {}
    }

    @Test func droppedTokenUnregisters() {
        let monitor = MemoryPressureMonitor()
        let box = Box()
        do {
            let token = monitor.register("short") { box.add($0) }
            withExtendedLifetime(token) { monitor.simulate(.warning) }
        }
        monitor.simulate(.critical)
        #expect(box.levels == [.warning])
        #expect(monitor.handlerNames.isEmpty)
    }

    @Test func startingTwiceIsHarmless() {
        let monitor = MemoryPressureMonitor()
        monitor.start()
        monitor.start()
        monitor.simulate(.warning)
        #expect(monitor.handledEvents == [.warning])
    }
}
