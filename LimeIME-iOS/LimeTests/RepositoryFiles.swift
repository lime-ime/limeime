import Foundation
import ZIPFoundation

/// The files of the repository that the tests open. The tests run without the checkout (Xcode Cloud), so the build of LimeTests
/// packs them into RepositoryFiles.zip of the test bundle: the build phase "Copy source fixtures to test bundle" has the list.
/// Nothing falls back to the checkout, so a file that is not in the list fails on every machine.
enum RepositoryFiles {
    /// A folder with the layout of the repository, unpacked one time in each test process
    static let root: URL = {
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
    }()

    private final class Marker {}

    /// `path` starts at the root of the repository.
    static func url(_ path: String) -> URL { root.appendingPathComponent(path) }
}

/// `path` starts in LimeIME-iOS.
func projectFileURL(_ path: String) -> URL { RepositoryFiles.url("LimeIME-iOS/" + path) }
