import Foundation
import XCTest
import ZIPFoundation
@testable import LimeIME

/// The files of the repository that the tests open. The tests run without the checkout (Xcode Cloud), so the build of LimeTests
/// packs them into RepositoryFiles.zip of the test bundle: the build phase "Copy source fixtures to test bundle" has the list.
/// Nothing falls back to the checkout, so a file that is not in the list fails on every machine.
enum RepositoryFiles {
    /// A folder with the layout of the repository, unpacked one time in each test process
    static let root: URL = {
#if SWIFT_PACKAGE // The Mac has no build phase for the archive, and its tests run in the checkout.
        // LimeIME-macOS/Tests/LimeDataTests/RepositoryFiles.swift, a link to this file.
        return (0..<4).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
#else
        guard let archive = Bundle(for: Marker.self).url(forResource: "RepositoryFiles", withExtension: "zip") else {
            fatalError("RepositoryFiles.zip is not in the test bundle")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("repository-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.unzipItem(at: archive, to: folder)
        } catch {
            fatalError("RepositoryFiles.zip cannot be unpacked: \(error)")
        }
        return folder
#endif
    }()

    private final class Marker {}

    /// `path` starts at the root of the repository.
    static func url(_ path: String) -> URL { root.appendingPathComponent(path) }
}

/// `path` starts in LimeIME-iOS.
func projectFileURL(_ path: String) -> URL { RepositoryFiles.url("LimeIME-iOS/" + path) }

/// A publication, a restore and an import ask for the first start of LIME 7, which runs in the background for some seconds. Until it
/// ends, it can write, publish and discard files beside its database, and it holds the lock of the first start of the app. A test
/// calls this before it deletes or replaces such files, or starts a first start of its own.
func waitForFirstStarts(file: StaticString = #filePath, line: UInt = #line) {
#if SWIFT_PACKAGE // The tests of the Mac (Package.swift) have one copy of the sources.
    let groups = [DBServer.askedFirstStarts]
#else
    // LimeTests compiles some sources of the app a second time, so there are two of them.
    let groups = [LimeIME.DBServer.askedFirstStarts, LimeTests.DBServer.askedFirstStarts]
#endif
    for group in groups {
        XCTAssertEqual(group.wait(timeout: .now() + 120), .success, "a first start does not end", file: file, line: line)
    }
}
