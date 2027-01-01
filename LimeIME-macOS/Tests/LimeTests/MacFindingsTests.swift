import XCTest
import AppKit
@testable import LIME
@testable import LimeMacCore

/// #446 and #449. The test of #447 is with the other tests of the 資料庫 page.
final class MacFindingsTests: XCTestCase {
    private let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../..").standardizedFileURL

    func testTheAppIsLocalizedInTraditionalChinese() throws {
        let data = try Data(contentsOf: package.appendingPathComponent("Info.plist"))
        let info = try XCTUnwrap(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let localizations = try XCTUnwrap(info["CFBundleLocalizations"] as? [String])
        for (system, expected) in [("zh-Hant-TW", "zh-Hant"), ("en-US", "en")] {
            XCTAssertEqual(Bundle.preferredLocalizations(from: localizations, forPreferences: [system]).first, expected)
        }
    }

    func testTheLicensePageIsShownFormattedInLIME() throws {
        let markdown = """
        # 版權說明

        - Jeremy Wu

        | Data | License |
        |------|---------|
        | `x.db` | [MIT](https://example.org/mit) |

        See <https://example.org/a> and https://example.org/b.

        1. One
        4. Four

          Indented a < b
        """
        let page = LicensePage.text(markdown)
        for text in ["版權說明", "Jeremy Wu", "x.db", "MIT", "4. Four", "Indented a < b"] {
            XCTAssertTrue(page.string.contains(text), text)
        }
        for mark in ["# ", "|", "`", "](", "<https"] { XCTAssertFalse(page.string.contains(mark), mark) }
        var links: [String] = []
        page.enumerateAttribute(.link, in: NSRange(location: 0, length: page.length)) { value, _, _ in
            if let value { links.append("\(value)") }
        }
        XCTAssertEqual(links, ["https://example.org/mit", "https://example.org/a", "https://example.org/b"])

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("LIME-license-\(UUID().uuidString).md")
        try Data(markdown.utf8).write(to: file)
        let activate = SettingsWindow.activate
        SettingsWindow.activate = {}
        defer {
            SettingsWindow.activate = activate
            LicensePage.window?.close()
            LicensePage.window = nil
            try? FileManager.default.removeItem(at: file)
        }
        LicensePage.show(file)
        XCTAssertEqual(LicensePage.window?.title, "版權說明")
        XCTAssertTrue(LicensePage.window?.isVisible == true)
    }
}
