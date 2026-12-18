import Foundation
import Testing
@testable import GitKit

/// M2-24: git calls are logged by subcommand only, never with paths or other arguments.
struct GitLogTests {
    @Test func subcommandSkipsOptionsAndPaths() {
        #expect(RunState.subcommand(["log", "--format=%H", "--", "/Users/ann/secret.txt"]) == "log")
        #expect(RunState.subcommand(["--no-pager", "cat-file", "--batch"]) == "cat-file")
        #expect(RunState.subcommand(["/Users/ann/x", "Secret.txt", "a=b"]) == "?")
        #expect(RunState.subcommand([]) == "?")
    }
}
