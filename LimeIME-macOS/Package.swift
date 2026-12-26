// swift-tools-version: 5.9
import PackageDescription
import Foundation

let library = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("../build/macos").standardizedFileURL.path
let package = Package(
    name: "LIME",
    platforms: [.macOS(.v13)],
    targets: [
        .systemLibrary(name: "CLime"),
        .target(name: "LimeMacCore", dependencies: ["CLime"], linkerSettings: [
            .unsafeFlags(["-L", library]), .linkedLibrary("lime_core"), .linkedLibrary("sqlite3")
        ]),
        .target(name: "CandidateUI", dependencies: ["LimeMacCore"]),
        .executableTarget(name: "LIME", dependencies: ["LimeMacCore", "CandidateUI"]),
        .testTarget(name: "LimeTests", dependencies: ["LimeMacCore", "CandidateUI"])
    ]
)
