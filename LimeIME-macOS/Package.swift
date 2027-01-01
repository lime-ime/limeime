// swift-tools-version: 5.9
import PackageDescription
import Foundation

let library = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("../build/macos").standardizedFileURL.path
let package = Package(
    name: "LIME",
    platforms: [.macOS(.v13)],
    // For the app target of LimeMac.xcodeproj (project.yml).
    products: [
        .library(name: "LimeMacCore", targets: ["LimeMacCore"]),
        .library(name: "LimeIME", targets: ["LimeIME"]),
        .library(name: "CandidateUI", targets: ["CandidateUI"])
    ],
    dependencies: [
        // The versions of the iPhone (LimeIME.xcodeproj, Package.resolved).
        .package(url: "https://github.com/groue/GRDB.swift", exact: "6.29.3"),
        .package(url: "https://github.com/weichsel/ZIPFoundation", exact: "0.9.20")
    ],
    targets: [
        .systemLibrary(name: "LimeCoreC"),
        .target(name: "LimeMacCore", dependencies: ["LimeCoreC"], linkerSettings: [
            .unsafeFlags(["-L", library]), .linkedLibrary("lime_core"), .linkedLibrary("sqlite3")
        ]),
        // The data layer of the iPhone: links to the files of LimeIME-iOS/Shared, and the host of the Mac.
        .target(name: "LimeIME", dependencies: ["LimeCoreC",
            .product(name: "GRDB", package: "GRDB.swift"), .product(name: "ZIPFoundation", package: "ZIPFoundation")],
            linkerSettings: [.unsafeFlags(["-L", library]), .linkedLibrary("lime_core"), .linkedLibrary("sqlite3")]),
        .target(name: "CandidateUI", dependencies: ["LimeMacCore"]),
        .executableTarget(name: "LIME", dependencies: ["LimeMacCore", "CandidateUI", "LimeIME"]),
        .testTarget(name: "LimeTests", dependencies: ["LIME", "LimeIME", "LimeMacCore", "CandidateUI",
            .product(name: "ZIPFoundation", package: "ZIPFoundation")]),
        // Tests of the iPhone, as links to LimeIME-iOS/LimeTests. They test the shared data layer on the Mac.
        .testTarget(name: "LimeDataTests", dependencies: ["LimeIME",
            .product(name: "GRDB", package: "GRDB.swift"), .product(name: "ZIPFoundation", package: "ZIPFoundation")])
    ]
)
