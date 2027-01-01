import XCTest
import AppKit
import Carbon
import SQLite3
import SwiftUI
@testable import LIME
@testable import LimeIME
@testable import LimeMacCore

private final class RecordingWindow: NSWindow {
    var calls: [String] = []
    override func makeKeyAndOrderFront(_ sender: Any?) { calls.append("key") }
    override func orderFrontRegardless() { calls.append("front") }
}

private func keyDown(_ code: Int, _ characters: String) throws -> NSEvent {
    try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: 0, context: nil, characters: characters, charactersIgnoringModifiers: characters,
        isARepeat: false, keyCode: UInt16(code)))
}

/// #414 and #411: the Settings window and 版權說明.
final class SettingsWindowTests: XCTestCase {
    func testSettingsWindowComesInFrontOfOtherApplications() {
        let window = RecordingWindow()
        let (make, activate) = (SettingsWindow.makeWindow, SettingsWindow.activate)
        defer { (SettingsWindow.makeWindow, SettingsWindow.activate, SettingsWindow.window) = (make, activate, nil) }
        var activated = 0
        SettingsWindow.window = nil
        SettingsWindow.makeWindow = { window }
        SettingsWindow.activate = { activated += 1 }
        SettingsWindow.show()
        XCTAssertEqual(activated, 1)
        XCTAssertEqual(window.calls, ["key", "front"])
    }

    /// The tests have no app bundle, so a file of the test stands in for the bundled page.
    func testTheLicenseButtonOfTheSetupPageOpensTheBundledPageInLIME() throws {
        _ = NSApplication.shared
        let original = try XCTUnwrap(class_getInstanceMethod(Bundle.self,
            NSSelectorFromString("URLForResource:withExtension:")))
        let stand = try XCTUnwrap(class_getInstanceMethod(Bundle.self, #selector(Bundle.repositoryURL(forResource:withExtension:))))
        let activate = SettingsWindow.activate
        SettingsWindow.activate = {}
        LicensePage.window?.close()
        LicensePage.window = nil
        method_exchangeImplementations(original, stand)
        defer {
            method_exchangeImplementations(original, stand)
            SettingsWindow.activate = activate
            LicensePage.window?.close()
            LicensePage.window = nil
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("LIME-license-\(UUID().uuidString).md")
        try Data("stand-in for the bundled page".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        Bundle.standIn = file
        MacSettingsHooks.install()
        MacSettings.showLicense()
        XCTAssertEqual(LicensePage.window?.title, "版權說明")
        XCTAssertTrue(LicensePage.window?.isVisible == true)
        let page = (LicensePage.window?.contentView as? NSScrollView)?.documentView as? NSTextView
        XCTAssertTrue(page?.string.contains("stand-in for the bundled page") == true)
    }
}

private extension Bundle {
    static var standIn: URL?

    @objc func repositoryURL(forResource name: String?, withExtension ext: String?) -> URL? {
        if self === Bundle.main, name == "版權說明", ext == "md" {
            return Bundle.standIn
        }
        return repositoryURL(forResource: name, withExtension: ext) // The original, after the exchange.
    }
}

/// #416: keys typed while the database is prepared.
final class PreparationTests: Fixture {
    private let host = TestHost()
    private var controller: LimeInputController!
    private var seed: URL!
    private var method: Any?
    private var selection: Any?
    private let gate = DispatchSemaphore(value: 0)
    private let queue = DispatchQueue(label: "org.limeime.tests.preparation")

    override func setUpWithError() throws {
        try super.setUpWithError()
        seed = folder.appendingPathComponent("seed.db")
        try FileManager.default.copyItem(at: database, to: seed)
        model = nil
        method = UserDefaults.standard.object(forKey: PreferenceKey.method)
        selection = UserDefaults.standard.object(forKey: PreferenceKey.selection)
        UserDefaults.standard.set("manual", forKey: PreferenceKey.selection)
        controller = LimeInputController()
    }

    override func tearDownWithError() throws {
        // The preparation writes into the folder until it ends.
        gate.signal()
        queue.sync {}
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        controller.commitComposition(host)
        controller = nil
        UserDefaults.standard.set(method, forKey: PreferenceKey.method)
        UserDefaults.standard.set(selection, forKey: PreferenceKey.selection)
        LimeInputController.database = nil
        LimeInputController.seed = nil
        try super.tearDownWithError()
    }

    /// Prepare with an open that does not end before the gate opens.
    private func load(_ chosen: InputMethod) {
        UserDefaults.standard.set(chosen.rawValue, forKey: PreferenceKey.method)
        LimeInputController.load(seed: seed, directory: folder, queue: queue, open: { [gate] seed, directory in
            gate.wait()
            return try Database.prepare(seed: seed, directory: directory)
        }, failed: { XCTFail("not prepared") })
    }

    private func wait(_ what: String, _ done: () -> Bool) {
        let limit = Date().addingTimeInterval(20)
        while !done(), Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(done(), what)
    }

    private func press(_ keys: [(Int, String)]) throws -> [Bool] {
        try keys.map { controller.handle(try keyDown($0.0, $0.1), client: host) }
    }

    private let sky = [(kVK_ANSI_E, "e"), (kVK_ANSI_V, "v"), (kVK_Space, " ")]
    private let hello = [(kVK_ANSI_S, "s"), (kVK_ANSI_U, "u"), (kVK_ANSI_3, "3"), (kVK_Return, "\r")]

    func testKeysWaitForASlowOpenAndAreComposed() throws {
        load(.dayi)
        XCTAssertEqual(try press(sky), [true, true, true])
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(host.text + host.marked, "")
        gate.signal()
        wait("composed") { !host.text.isEmpty }
        XCTAssertEqual(host.text, "天")
    }

    func testSwitchingMethodGivesHeldKeysBack() throws {
        load(.dayi)
        XCTAssertEqual(try press(Array(sky.prefix(2))), [true, true])
        // Control–Space: 英數模式, and back.
        let toggle = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .control,
            timestamp: 0, windowNumber: 0, context: nil, characters: " ", charactersIgnoringModifiers: " ",
            isARepeat: false, keyCode: UInt16(kVK_Space)))
        XCTAssertTrue(controller.handle(toggle, client: host))
        XCTAssertEqual(host.text, "ev")
        XCTAssertTrue(controller.handle(toggle, client: host))
        gate.signal()
        wait("ready") { LimeInputController.database != nil }
        XCTAssertEqual(host.text, "ev")
    }

    /// The controller's own secure-input check: no key is taken or held, and nothing is written.
    func testSecureInputTakesNoKey() throws {
        let system = LimeInputController.secureInput
        defer { LimeInputController.secureInput = system }
        LimeInputController.secureInput = { true }
        load(.phonetic)
        XCTAssertEqual(try press(hello), [false, false, false, false])
        gate.signal()
        wait("ready") { LimeInputController.database != nil }
        XCTAssertEqual(try press(hello), [false, false, false, false])
        XCTAssertEqual(host.text + host.marked, "")
    }

    /// The keys that DIME 2 gives to the application from a one-line 聯想字詞 list (#415).
    func testCursorKeysReachTheApplicationFromTheNextWords() throws {
        LimeInputController.load(seed: seed, directory: folder, queue: queue, failed: { XCTFail("not prepared") })
        UserDefaults.standard.set("phonetic", forKey: PreferenceKey.method)
        wait("ready") { LimeInputController.database != nil }
        for code in [kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow, kVK_PageUp, kVK_PageDown,
                     kVK_Home, kVK_End] {
            XCTAssertEqual(try press(hello), [true, true, true, true])
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            XCTAssertEqual(try press([(code, "\u{F702}")]), [false], "key \(code)")
        }
    }

    func testALookupOutlastsACommitLock() throws {
        _ = try Database.prepare(seed: seed, directory: folder)
        let reader = try Model(file: database)
        var other: OpaquePointer?
        XCTAssertEqual(sqlite3_open(database.path, &other), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(other, "BEGIN EXCLUSIVE", nil, nil, nil), SQLITE_OK)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) {
            sqlite3_exec(other, "COMMIT", nil, nil, nil)
            sqlite3_close(other)
        }
        XCTAssertFalse(reader.words("phonetic", "su3").isEmpty)
    }
}

/// 聯想預選 highlights as DIME 2 does: from the next words after the preceding text.
final class PreselectionTests: Fixture {
    /// The candidates of 注音 ㄑㄧˋ and the highlighted one, after this preceding text.
    private func convert(after text: String?) throws -> Page {
        var options = Options()
        options.selection = .preselect
        let client = FakeClient()
        client.precedingText = text
        let document = Document(model: model, next: nil, options: options) { _ in }
        for key in "fu4" { XCTAssertTrue(document.handle(.character(key), client: client)) }
        return try XCTUnwrap(document.page)
    }

    private func expected(_ page: Page, after text: String) throws -> Int {
        let first = Array(page.words.prefix(page.keys.count))
        let words = try NextWords(file: database).words(text, last: 0, limit: 1000)
        return try XCTUnwrap(words.lazy.compactMap { first.firstIndex(of: $0.text) }.first)
    }

    func testHighlightFollowsTheLearnedNextWords() throws {
        let before = try convert(after: "天")
        XCTAssertEqual(before.words[before.selected], "氣")
        for _ in 0..<60 {
            XCTAssertTrue(Learning(pick: Learning.Pick(before: "天", word: "汽")).write(to: model))
        }
        let after = try convert(after: "天")
        XCTAssertEqual(after.words, before.words, "no candidate moves")
        XCTAssertEqual(after.words[after.selected], "汽")
        XCTAssertEqual(after.selected, try expected(after, after: "天"))
    }
}

/// 注音 Space, as DIME 2 with its default 空白鍵換頁.
final class PhoneticSpaceTests: Fixture {
    func testSpaceCommitsFromAListOfOnePageAndTurnsALongerOne() throws {
        let client = FakeClient()
        var options = Options()
        // Unicode ExtAB lists the whole table. With Big5 the code 1i7 has no list to test.
        options.charsetScope = 2
        let document = Document(model: model, next: nil, options: options) { _ in }
        for key in "1i7" { XCTAssertTrue(document.handle(.character(key), client: client)) }
        let short = try XCTUnwrap(document.page)
        XCTAssertLessThanOrEqual(short.words.count, short.keys.count)
        XCTAssertTrue(document.handle(.space, client: client))
        XCTAssertEqual(client.text, short.words[0])
        for key in "u4" { XCTAssertTrue(document.handle(.character(key), client: client)) }
        XCTAssertTrue(document.handle(.space, client: client))
        XCTAssertEqual(document.page?.start, document.page?.keys.count)
        XCTAssertEqual(client.text, short.words[0])
    }
}
