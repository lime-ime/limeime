import XCTest
@testable import LimeIME

/// Item 206, part 2: what the Mac answers to the shared data layer.
final class MacHostTests: XCTestCase {
    func testABackupOfTheMacSaysMacos() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: file) }
        DBServer().backupPreferenceCompatibilityManifest(file: file)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        XCTAssertEqual(root["sourcePlatform"] as? String, "macos")
    }
}
