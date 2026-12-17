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
    .executable(name: "zdd-bench", targets: ["zdd-bench"]),
]

var targets: [Target] = [
    module("DiffCore"),
    module("GitKit", deps: ["DiffCore"]),
    module("Highlight", deps: [treeSitter]),
    module("ReviewStore", deps: ["GitKit", "DiffCore", grdb]),
    module("RepoWatch"),
    .target(name: "TestSupport", dependencies: ["GitKit"], path: "Packages/TestSupport/Sources/TestSupport", swiftSettings: strict),
    .executableTarget(name: "zdd-bench", dependencies: ["GitKit", "DiffCore"],
                      path: "Tools/zdd-bench", swiftSettings: strict),
    tests("DiffCore", deps: ["DiffCore", "TestSupport"]),
    tests("GitKit", deps: ["GitKit", "DiffCore", "TestSupport"]),
    tests("Highlight", deps: ["Highlight"]),
    tests("ReviewStore", deps: ["ReviewStore", "DiffCore", "GitKit", "TestSupport"]),
    tests("RepoWatch", deps: ["RepoWatch"]),
]

#if os(macOS)
products += [
    .library(name: "DiffUI", targets: ["DiffUI"]),
    .library(name: "AppFeature", targets: ["AppFeature"]),
]
targets += [
    module("DiffUI", deps: ["DiffCore", "Highlight"]),
    module("AppFeature", deps: ["GitKit", "DiffCore", "Highlight", "ReviewStore", "RepoWatch", "DiffUI"]),
    tests("DiffUI", deps: ["DiffUI", "DiffCore"]),
]
#endif

let package = Package(
    name: "ZoxDiffDesk",
    platforms: [.macOS(.v15)],
    products: products,
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift", from: "7.0.0"),
        .package(url: "https://github.com/ChimeHQ/SwiftTreeSitter", from: "0.9.0"),
    ],
    targets: targets,
    swiftLanguageModes: [.v6]
)
