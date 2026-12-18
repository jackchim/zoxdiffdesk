import DiffCore
import Foundation
import Testing
@testable import GitKit
import TestSupport

/// 1.1-07: a blob's size is read without the blob, and matches what `blob(_:)` returns.
@Suite(.timeLimit(.minutes(2)))
struct BlobSizeTests {
    @Test func sizeMatchesTheBlob() async throws {
        let repo = try TestRepo()
        let bytes = Data((0..<3000).map { UInt8($0 % 251) })
        try repo.write("bin.dat", data: bytes)
        try repo.write("empty", "")
        _ = try repo.commit("one")
        let b = CLIGitBackend(git: try await locateGit(), repo: repo.url)
        for path in ["bin.dat", "empty"] {
            let hex = try repo.output(["rev-parse", "HEAD:\(path)"]).trimmingCharacters(in: .whitespacesAndNewlines)
            let oid = try #require(ObjectID(hex: hex))
            let size = try await b.blobSize(oid)
            #expect(size == (try await b.blob(oid)).count)
        }
        let missing = try #require(ObjectID(hex: String(repeating: "1", count: 40)))
        await #expect(throws: (any Error).self) { try await b.blobSize(missing) }
    }

    @Test func fakeBackendAgrees() async throws {
        var builder = FakeRepositoryBuilder()
        let oid = builder.blob(Data("abcde".utf8))
        let fake = builder.build()
        #expect(try await fake.blobSize(oid) == 5)
        let unknown = try #require(ObjectID(hex: String(repeating: "f", count: 40)))
        await #expect(throws: GitError.self) { try await fake.blobSize(unknown) }
    }
}
