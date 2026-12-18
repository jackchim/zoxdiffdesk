@testable import AppFeature
import Foundation
import RepoWatch
import Testing
import TestSupport

/// M2-12: searching the commit list and filtering it by path.
@MainActor
struct CommitFilterTests {
    @Test func testSearchAndPathFilter() async throws {
        let repo = try TestRepo()
        try repo.write("src/a.swift", "let a = 1\n"); try repo.commit("Add the parser")
        try repo.write("docs/guide.md", "# Guide\n"); try repo.commit("Write the guide")
        try repo.write("src/a.swift", "let a = 2\n"); try repo.commit("Fix the parser")
        try repo.write("docs/guide.md", "# Guide\n\nMore.\n"); try repo.commit("Fix a typo in the guide")
        let launch = try Launch(env: try AppEnvironment())
        _ = try await launch.open(repo.url)
        let model = launch.model

        model.searchText = "fix"
        #expect(model.visibleCommits.map(\.subject) == ["Fix a typo in the guide", "Fix the parser"])
        model.searchText = "PARSER fix"
        #expect(model.visibleCommits.map(\.subject) == ["Fix the parser"])
        model.searchText = "nothing like this"
        #expect(model.visibleCommits.isEmpty)
        model.searchText = ""

        await model.show(path: "docs")
        #expect(model.pathFilter == "docs")
        #expect(model.commits.map(\.subject) == ["Fix a typo in the guide", "Write the guide"])
        model.searchText = "typo"
        #expect(model.visibleCommits.map(\.subject) == ["Fix a typo in the guide"])

        // The filters stay when history reloads after a new commit.
        try repo.write("docs/guide.md", "# Guide\n\nMore typos.\n"); try repo.commit("Another typo")
        try repo.write("src/a.swift", "let a = 3\n"); try repo.commit("A typo in code")
        await model.repositoryChanged([.refsChanged])
        #expect(model.visibleCommits.map(\.subject) == ["Another typo", "Fix a typo in the guide"])

        await model.show(path: "")
        #expect(model.commits.count == 6)
    }
}
