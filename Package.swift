// swift-tools-version: 6.0
// ZoxDiffDesk — module layout follows design plan v1.3, §4.2 and appendix A.1.
// Pure-Swift modules (DiffCore, GitKit, Highlight, ReviewStore, RepoWatch) build and test on
// macOS and Linux. AppKit/SwiftUI modules (DiffUI, AppFeature) are added only on macOS.
import PackageDescription

let strict: [SwiftSetting] = [
    .enableUpcomingFeature("ExistentialAny"),
]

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
    module("Highlight"),
    module("ReviewStore", deps: ["GitKit"]),
    module("RepoWatch"),
    .target(name: "TestSupport", dependencies: ["GitKit"], path: "Packages/TestSupport/Sources/TestSupport", swiftSettings: strict),
    .executableTarget(name: "zdd-bench", dependencies: ["GitKit", "DiffCore"],
                      path: "Tools/zdd-bench", swiftSettings: strict),
    tests("DiffCore", deps: ["DiffCore", "TestSupport"]),
    tests("GitKit", deps: ["GitKit", "DiffCore", "TestSupport"]),
    tests("Highlight", deps: ["Highlight"]),
    tests("ReviewStore", deps: ["ReviewStore", "DiffCore", "GitKit"]),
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
    targets: targets,
    swiftLanguageModes: [.v6]
)
