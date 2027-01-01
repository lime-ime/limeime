import AppKit
import Carbon
import XCTest
import LimeIME
@testable import LIME
@testable import LimeIME
@testable import LimeMacCore

/// A new installation: the lime.db of LIME 7, without input tables. LIME_MODEL names it, and LIME_TABLES the folder
/// `Database` of the repository.
final class FreshInstallTests: XCTestCase {
    func testDownloadedTablesTypeAtOnce() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let supplied = environment["LIME_MODEL"], let tables = environment["LIME_TABLES"] else {
            throw XCTSkip("LIME_MODEL and LIME_TABLES")
        }
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent("LIME-fresh-" + UUID().uuidString)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let saved = UserDefaults.standard.object(forKey: PreferenceKey.method)
        let available = Preferences.availableMethods, offer = LimeInputController.offerDownload
        var offered = 0
        LimeInputController.offerDownload = { offered += 1 }
        LimeInputController.offeredDownload = false
        LimeInputController.secureInput = { false }
        MacTables.folder = URL(fileURLWithPath: tables)
        defer {
            MacTables.folder = nil
            LimeInputController.offerDownload = offer
            LimeInputController.database = nil
            LimeInputController.seed = nil
            UserDefaults.standard.set(saved, forKey: PreferenceKey.method)
            Preferences.availableMethods = available
            try? manager.removeItem(at: folder)
        }
        let seed = URL(fileURLWithPath: supplied)
        func wait(_ what: String, _ done: () -> Bool) {
            let limit = Date().addingTimeInterval(120)
            while !done(), Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            XCTAssertTrue(done(), what)
        }
        LimeInputController.load(seed: seed, directory: folder, failed: { XCTFail("not prepared") })
        wait("open") { LimeInputController.database != nil && !LimeInputController.preparing }
        XCTAssertEqual(Preferences.availableMethods, [])

        // Without a table, the keys stay with the application, and the download page opens one time.
        let host = TestHost()
        let controller: LimeInputController = LimeInputController()
        defer { controller.commitComposition(host) }
        func press(_ code: Int, _ characters: String) throws -> Bool {
            controller.handle(try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: 0, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: UInt16(code))), client: host)
        }
        XCTAssertFalse(try press(kVK_ANSI_S, "s"))
        XCTAssertFalse(try press(kVK_ANSI_U, "u"))
        wait("offered") { offered == 1 }

        let page = MethodsModel()
        for table in MacTables.tables {
            for source in MacTables.sources(table) {
                page.download(source, preserveLearning: true)
                wait(source.id) {
                    if page.question != nil { page.replaceTable() }
                    return page.busy == nil
                }
                XCTAssertNil(page.message[table], source.id)
                XCTAssertGreaterThan(page.installed[table]?.rows ?? 0, 10_000, source.id)
            }
        }
        XCTAssertEqual(Preferences.availableMethods, InputMethod.allCases)
        XCTAssertEqual(offered, 1)

        // Typing works now, without a restart.
        UserDefaults.standard.set("phonetic", forKey: PreferenceKey.method)
        for (code, characters) in [(kVK_ANSI_S, "s"), (kVK_ANSI_U, "u"), (kVK_ANSI_3, "3"), (kVK_Return, "\r")] {
            XCTAssertTrue(try press(code, characters), characters)
        }
        XCTAssertEqual(host.text + host.marked, "你")

        // The database has no emoji rows; emoji.bin of the app has them.
        let emoji = URL(fileURLWithPath: tables).appendingPathComponent("../native/lime-core/src/emoji/emoji.bin")
        EmojiList.data = emoji.standardizedFileURL
        defer { EmojiList.data = nil }
        EmojiList.forget()
        XCTAssertFalse(EmojiList.find("笑", database: try XCTUnwrap(LimeInputController.database)).isEmpty)

        // The next start keeps the user database.
        let live = try XCTUnwrap(LimeInputController.database)
        let count = "SELECT (SELECT count(*) FROM phonetic)+(SELECT count(*) FROM array)+(SELECT count(*) FROM cj)+(SELECT count(*) FROM dayi)"
        let rows = try Database.sql(live, [count])
        _ = try Database.prepare(seed: seed, directory: folder)
        XCTAssertEqual(try Database.sql(live, [count]), rows)
        for (table, code) in [("phonetic", "su3"), ("array", "a"), ("cj", "a"), ("dayi", "a")] {
            XCTAssertFalse(try Model(file: live).words(table, code).isEmpty, table)
        }
    }
}
