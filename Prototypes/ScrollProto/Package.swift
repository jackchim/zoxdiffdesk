// swift-tools-version: 6.0
// M0-05 / M0-06 prototype: 100k-row NSTableView + Core Text diff, and cross-row selection.
// Standalone on purpose (design plan WBS M0-05): it does not depend on the app modules.
import PackageDescription

let package = Package(
    name: "ScrollProto",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "ScrollProtoCore"),
        .executableTarget(name: "scroll-proto", dependencies: ["ScrollProtoCore"]),
        .testTarget(name: "ScrollProtoCoreTests", dependencies: ["ScrollProtoCore"]),
    ],
    swiftLanguageModes: [.v6]
)
