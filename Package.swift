// swift-tools-version: 6.0
// ZoxDiffDesk — module layout follows design plan v1.3, §4.2 and appendix A.1.
// Pure-Swift modules (DiffCore, GitKit, Highlight, ReviewStore, RepoWatch) build and test on
// macOS and Linux. AppKit/SwiftUI modules (DiffUI, AppFeature) are added only on macOS.
import Foundation
import PackageDescription

// CI sets ZDD_WERROR=1 so warnings in our own targets fail the build. Passing
// -Xswiftc -warnings-as-errors instead would also hit GRDB and SwiftTreeSitter.
let strict: [SwiftSetting] = {
    var s: [SwiftSetting] = [.enableUpcomingFeature("ExistentialAny")]
    if ProcessInfo.processInfo.environment["ZDD_WERROR"] == "1" {
        s.append(.unsafeFlags(["-warnings-as-errors"]))
    }
    return s
}()

// Third-party dependencies (decisions D4 and D5, confirmed at the M0-09 gate).
let grdb: Target.Dependency = .product(name: "GRDB", package: "GRDB.swift")
let treeSitter: Target.Dependency = .product(name: "SwiftTreeSitter", package: "SwiftTreeSitter")
// tree-sitter's C library itself; the highlighter calls its query API directly (M1-07).
let treeSitterC: Target.Dependency = .product(name: "TreeSitter", package: "tree-sitter")

func module(_ name: String, deps: [Target.Dependency] = []) -> Target {
    .target(name: name, dependencies: deps,
            path: "Packages/\(name)/Sources/\(name)", swiftSettings: strict)
}

func tests(_ name: String, deps: [Target.Dependency]) -> Target {
    .testTarget(name: "\(name)Tests", dependencies: deps,
                path: "Packages/\(name)/Tests/\(name)Tests", swiftSettings: strict)
}

var products: [Product] = [
    .library(name: "DiffCore", targets: ["DiffCore"]),
    .library(name: "GitKit", targets: ["GitKit"]),
    .library(name: "Highlight", targets: ["Highlight"]),
    .library(name: "ReviewStore", targets: ["ReviewStore"]),
    .library(name: "RepoWatch", targets: ["RepoWatch"]),
    .library(name: "Diagnostics", targets: ["Diagnostics"]),
    .executable(name: "zdd-bench", targets: ["zdd-bench"]),
]

var targets: [Target] = [
    module("DiffCore"),
    // Local logs and the diagnostic report (M2-24); no dependencies, so every module can log.
    module("Diagnostics"),
    module("GitKit", deps: ["DiffCore", "Diagnostics"]),
    // Bundled grammars (decision D4, M1-07 and M3-09); see Grammars/README.md.
    // yaml/src/schema.core.c is not compiled on its own: the YAML scanner includes it.
    .target(name: "TreeSitterGrammars", path: "Packages/Highlight/Grammars",
            exclude: ["README.md", "yaml/src/schema.core.c"]
                + ["bash", "c", "cmake", "cpp", "css", "devicetree", "go", "html", "java", "javascript", "json",
                   "kotlin", "make", "markdown", "python", "rust", "sql", "swift", "toml", "typescript", "verilog",
                   "yaml"].map { "\($0)/LICENSE" },
            publicHeadersPath: "include",
            cSettings: [.unsafeFlags(["-w"])]),
    .target(name: "Highlight", dependencies: ["DiffCore", treeSitter, treeSitterC, "TreeSitterGrammars"],
            path: "Packages/Highlight/Sources/Highlight",
            resources: [.copy("Queries")], swiftSettings: strict),
    module("ReviewStore", deps: ["GitKit", "DiffCore", "Diagnostics", grdb]),
    module("RepoWatch"),
    .target(name: "TestSupport", dependencies: ["GitKit"], path: "Packages/TestSupport/Sources/TestSupport", swiftSettings: strict),
    .executableTarget(name: "zdd-bench", dependencies: ["GitKit", "DiffCore", "Highlight"],
                      path: "Tools/zdd-bench", swiftSettings: strict),
    tests("DiffCore", deps: ["DiffCore", "TestSupport"]),
    tests("GitKit", deps: ["GitKit", "DiffCore", "TestSupport"]),
    tests("Highlight", deps: ["Highlight", "DiffCore"]),
    tests("ReviewStore", deps: ["ReviewStore", "DiffCore", "GitKit", "TestSupport", grdb]),
    tests("RepoWatch", deps: ["RepoWatch", "TestSupport"]),
    tests("Diagnostics", deps: ["Diagnostics", "TestSupport"]),
]

#if os(macOS)
products += [
    .library(name: "DiffUI", targets: ["DiffUI"]),
    .library(name: "AppFeature", targets: ["AppFeature"]),
]
targets += [
    // English and Simplified Chinese text is edited in each module's Strings/Localizable.xcstrings;
    // the bundle ships the .lproj tables generated from it (ci/check-strings.sh --write), because
    // `swift build` copies a catalog without compiling it.
    .target(name: "DiffUI", dependencies: ["DiffCore", "Highlight"],
            path: "Packages/DiffUI/Sources/DiffUI", exclude: ["Strings"], resources: [.process("Resources")], swiftSettings: strict),
    .target(name: "AppFeature", dependencies: ["GitKit", "DiffCore", "Highlight", "ReviewStore", "RepoWatch", "DiffUI", "Diagnostics"],
            path: "Packages/AppFeature/Sources/AppFeature", exclude: ["Strings"], resources: [.process("Resources")], swiftSettings: strict),
    tests("DiffUI", deps: ["DiffUI", "DiffCore"]),
    tests("AppFeature", deps: ["AppFeature", "DiffUI", "GitKit", "DiffCore", "ReviewStore", "RepoWatch", "Diagnostics", "TestSupport"]),
]
#endif

let package = Package(
    name: "ZoxDiffDesk",
    defaultLocalization: "en",
    platforms: [.macOS(.v15)],
    products: products,
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift", from: "7.0.0"),
        .package(url: "https://github.com/ChimeHQ/SwiftTreeSitter", from: "0.9.0"),
        .package(url: "https://github.com/tree-sitter/tree-sitter", from: "0.25.0"),
    ],
    targets: targets,
    swiftLanguageModes: [.v6]
)
