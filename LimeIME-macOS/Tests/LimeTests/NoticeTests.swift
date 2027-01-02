import AppKit
import Carbon
import InputMethodKit
import XCTest
@testable import LIME
@testable import LimeMacCore

/// An emoji of the test words, not a Chinese character.
private func isEmoji(_ text: String) -> Bool { (text.unicodeScalars.first?.value ?? 0) >= 0x1F000 }

/// Sound, notices, emoji and 行列30 Big5 of DIME 2. The keys are written out, so these tests also build without them.
final class NoticeOptionTests: Fixture {
    private let suite = "org.limeime.tests.notice." + UUID().uuidString
    private var defaults: UserDefaults!
    private var available: [InputMethod] = []
    private let client = FakeClient()
    private var notices: [String] = []
    private var beeps = 0
    private var saved: [Learning] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        available = Preferences.availableMethods
        Preferences.availableMethods = InputMethod.allCases
        try add("cj", "zzzx", ["貓", "狗"])
        try add("cj", "zzzy", ["貓"])
        try add("cj", "zzzw", ["貓", "狗", "明", "朋"])
        model = try Model(file: database)
    }

    override func tearDownWithError() throws {
        Preferences.availableMethods = available
        defaults.removePersistentDomain(forName: suite)
        try super.tearDownWithError()
    }

    private func add(_ table: String, _ code: String, _ words: [String]) throws {
        for word in words {
            _ = try Database.sql(database, ["INSERT INTO \(table)(code,word,score,basescore) VALUES('\(code)','\(word)',0,0)"])
        }
    }

    private func document(_ method: String) -> Document {
        defaults.set(method, forKey: "method")
        client.text = ""
        client.marked = ""
        notices = []
        beeps = 0
        saved = []
        let doc = Document(model: model, next: nil, options: Preferences.options(from: defaults)) { [unowned self] learning in
            saved.append(learning)
            _ = learning.write(to: model)
        }
        doc.notice = { [unowned self] in notices.append($0) }
        doc.beep = { [unowned self] in beeps += 1 }
        return doc
    }

    private func type(_ keys: String, _ doc: Document) {
        for key in keys {
            XCTAssertTrue(doc.handle(key == " " ? .space : .character(key), client: client), "key \(key)")
        }
    }

    private func listed(_ method: String, _ keys: String) -> [String] {
        let doc = document(method)
        type(keys, doc)
        return doc.page?.words ?? []
    }

    private func used() throws -> String {
        try Database.sql(database, ["SELECT coalesce(group_concat(value), '') FROM emoji_user WHERE use_count > 0"]) ?? ""
    }

    // 錯誤提示音 and 錯誤提示音顯示通知.

    func testEachHalfOfTheErrorCanBeOff() {
        type("zzzv ", document("cj"))
        XCTAssertEqual(beeps, 1)
        XCTAssertEqual(notices, ["錯誤組字"])
        defaults.set(false, forKey: "doBeep-cj")
        type("zzzv ", document("cj"))
        XCTAssertEqual(beeps, 0)
        XCTAssertEqual(notices, ["錯誤組字"])
        defaults.set(true, forKey: "doBeep-cj")
        defaults.set(false, forKey: "doBeepNotify-cj")
        type("zzzv ", document("cj"))
        XCTAssertEqual(beeps, 1)
        XCTAssertEqual(notices, [])
    }

    func testAKeyPastTheLimitSays錯誤組字() {
        type("aaaaab", document("cj"))
        XCTAssertEqual(notices, ["錯誤組字"])
    }

    func testA注音ErrorIsOnlyASound() throws {
        _ = try Database.sql(database, ["DELETE FROM phonetic WHERE code='su3'"])
        model = try Model(file: database)
        type("su3", document("phonetic"))
        XCTAssertEqual(beeps, 1)
        XCTAssertEqual(notices, [])
    }

    // 候選字提示音.

    func test大易SoundsForMoreThanOneCandidate() throws {
        _ = try Database.sql(database, ["DELETE FROM dayi"])
        try add("dayi", "zzzz", ["明", "朋"])
        try add("dayi", "zzzv", ["明"])
        model = try Model(file: database)
        type("zzzz ", document("dayi"))
        XCTAssertEqual(beeps, 0, "off by default")
        defaults.set(true, forKey: "doBeepOnCandi-dayi")
        defaults.set(false, forKey: "doBeep-dayi")
        type("zzzz ", document("dayi"))
        XCTAssertEqual(beeps, 1, "it does not depend on 錯誤提示音")
        type("zzzv ", document("dayi"))
        XCTAssertEqual(beeps, 0)
        defaults.set(true, forKey: "doBeepOnCandi-cj")
        type("zzzx ", document("cj"))
        XCTAssertEqual(beeps, 0)
    }

    // 候選字包含表情符號.

    func testUpToEightEmojiFollowTheWords() {
        XCTAssertEqual(listed("cj", "zzzx "), ["貓", "狗"])
        defaults.set(true, forKey: "emojiCandidate-cj")
        let words = listed("cj", "zzzx ")
        XCTAssertEqual(Array(words.prefix(2)), ["貓", "狗"])
        XCTAssertEqual(words.count, 10)
        XCTAssertTrue(words.dropFirst(2).allSatisfy(isEmoji), "\(words)")
    }

    func testAPickedEmojiIsSentAndCounted() throws {
        defaults.set(true, forKey: "emojiCandidate-cj")
        let doc = document("cj")
        type("zzzx ", doc)
        let words = try XCTUnwrap(doc.page).words
        XCTAssertGreaterThan(words.count, 2)
        guard words.count > 2 else { return }
        type("3", doc)
        XCTAssertEqual(client.text, words[2])
        XCTAssertEqual(saved.compactMap(\.pick?.word), [words[2]])
        XCTAssertEqual(try used(), words[2])
    }

    func testSpaceCountsOnlyTheWordsForItsPages() {
        defaults.set(true, forKey: "emojiCandidate-cj")
        defaults.set(true, forKey: "spaceAsPageDown-cj")
        let doc = document("cj")
        type("zzzw ", doc)
        XCTAssertEqual(doc.page?.words.count, 12)
        type(" ", doc)
        XCTAssertEqual(client.text, "貓")
    }

    func testOnlyListsOfATypedCodeHaveEmoji() {
        defaults.set(true, forKey: "emojiCandidate-cj")
        let wildcard = listed("cj", "zzz? ")
        XCTAssertGreaterThan(wildcard.count, 1, "the words of the three codes")
        XCTAssertFalse(wildcard.contains(where: isEmoji), "a wildcard code")
        type("zzzy ", document("cj"))
        XCTAssertEqual(client.text, "貓", "one word goes out at once")
        defaults.set(true, forKey: "autoCompose-cj")
        XCTAssertTrue(listed("cj", "zzzx").contains(where: isEmoji))
        XCTAssertFalse(listed("cj", "zzz").contains(where: isEmoji), "the first word needs more codes")
    }

    func testAnEmojiReplacesTheWordOfASentence() throws {
        defaults.set(true, forKey: "emojiCandidate-cj")
        defaults.set("smart", forKey: "selectionMode-cj")
        let doc = document("cj")
        type("zzzx ", doc)
        XCTAssertTrue(doc.handle(.down, client: client))
        var page = try XCTUnwrap(doc.page)
        let place = page.words.firstIndex(where: isEmoji)
        XCTAssertNotNil(place)
        guard let place else { return }
        let emoji = page.words[place]
        doc.click(place, revision: page.revision, client: client)
        XCTAssertEqual(client.marked, emoji)
        XCTAssertTrue(doc.handle(.backspace, client: client))
        XCTAssertEqual(client.marked, "", "the emoji is one unit")

        type("zzzx ", doc)
        XCTAssertTrue(doc.handle(.down, client: client))
        page = try XCTUnwrap(doc.page)
        doc.click(try XCTUnwrap(page.words.firstIndex(of: emoji)), revision: page.revision, client: client)
        XCTAssertTrue(doc.handle(.enter, client: client))
        XCTAssertEqual(client.text, emoji)
        XCTAssertEqual(try used(), emoji)
        XCTAssertFalse(saved.flatMap(\.records).contains { $0.word.contains(emoji) })
    }

    func test二碼模式GivesTheEmojiToTheKeypadAndTheOpenedList() throws {
        _ = try Database.sql(database, ["DELETE FROM dayi"])
        try add("dayi", "abz", ["貓", "狗"])
        model = try Model(file: database)
        defaults.set(true, forKey: "dayiTwoCode-dayi")
        defaults.set(true, forKey: "emojiCandidate-dayi")
        var doc = document("dayi")
        type("az", doc)
        let words = try XCTUnwrap(doc.page).words
        XCTAssertEqual(Array(words.prefix(2)), ["貓", "狗"])
        XCTAssertGreaterThan(words.count, 2)
        guard words.count > 2 else { return }
        // The third selection key gives its mark.
        type("]", doc)
        XCTAssertFalse(client.marked.contains(where: { isEmoji(String($0)) }), client.marked)

        doc = document("dayi")
        type("az", doc)
        XCTAssertTrue(doc.handle(.keypad("3", shifted: false), client: client))
        XCTAssertEqual(client.marked, words[2])

        defaults.set(false, forKey: "dayiTwoCodeLiveList-dayi")
        doc = document("dayi")
        type("az", doc)
        XCTAssertTrue(doc.handle(.down, client: client))
        type("]", doc)
        XCTAssertEqual(client.marked, words[2])
    }

    // 行列30 Big5.

    func test行列HasTheLabelsOfDIME() {
        XCTAssertEqual(ArrayScope.allCases.map(\.title), ["行列30 Big5 (繁體中文)", "行列30 Unicode Ext-A",
            "行列30 Unicode Ext-AB", "行列30 Unicode Ext-A~D", "行列30 Unicode Ext-A~J", "行列40 Big5"])
    }

    private func arrayRows() throws {
        try add("array", "qzqz", ["明", "㐀", "碁", "明好"])
        model = try Model(file: database)
    }

    func test行列30Big5HidesWhatCodePage950DoesNotHave() throws {
        try arrayRows()
        XCTAssertEqual(listed("array", "qzqz "), ["明", "㐀", "碁", "明好"])
        defaults.set(5, forKey: "arrayExtensions")
        XCTAssertEqual(listed("array", "qzqz "), ["明", "碁", "明好"])
        // A wildcard code is filtered too.
        XCTAssertFalse(listed("array", "qzq? ").contains("㐀"))
    }

    func test打滿四碼自動上字OfBig5SendsAtTheFourthKey() throws {
        try arrayRows()
        defaults.set(5, forKey: "arrayExtensions")
        defaults.set(true, forKey: "arrayAutoCommit-array")
        let doc = document("array")
        type("qzqz", doc)
        XCTAssertEqual(client.text, "明", "only the original Big5 character is left")
        XCTAssertTrue(doc.handle(.space, client: client), "DIME 2 takes this Space")
        XCTAssertFalse(doc.handle(.space, client: client))
        XCTAssertEqual(client.text, "明")
        // The symbol codes stay.
        type("w1", doc)
        XCTAssertTrue(doc.handle(.space, client: client))
        XCTAssertEqual(client.text, "明，")
    }
}

/// The notices of the running controller, and settings that change while an application is open.
final class NoticeControllerTests: Fixture {
    private let host = TestHost()
    private var controller: LimeInputController!
    private let secureInput = LimeInputController.secureInput
    private var saved: [String: Any?] = [:]
    private var available: [InputMethod] = []
    private let queue = DispatchQueue(label: "org.limeime.tests.notices")
    private let keys = ["method", "smart", "selectionMode", "selectionMode-cj", "defaultInputMode-cj", "autoCompose-cj",
                        "doBeepNotify-cj", "emojiCandidate-cj",
                        "shiftSwitchesEnglish-cj", "shiftSwitchesEnglish-phonetic",
                        "reverseLookup-cj"]

    override func setUpWithError() throws {
        try super.setUpWithError()
        _ = NSApplication.shared
        // Another program of the Mac can hold secure input while the tests run.
        LimeInputController.secureInput = { false }
        available = Preferences.availableMethods
        for key in keys {
            saved[key] = UserDefaults.standard.object(forKey: key)
            UserDefaults.standard.removeObject(forKey: key)
        }
        UserDefaults.standard.set("cj", forKey: "method")
        LimeInputController.resetModes()
        let seed = folder.appendingPathComponent("seed.db")
        try FileManager.default.copyItem(at: database, to: seed)
        for word in ["貓", "狗"] {
            _ = try Database.sql(database, ["INSERT INTO cj(code,word,score,basescore) VALUES('zzzx','\(word)',0,0)"])
        }
        // A personal database of an earlier version has no emoji rows.
        // The full-text index reads emoji_data, so it goes first. Rows removed only from the table leave it malformed.
        _ = try Database.sql(database, ["DELETE FROM emoji_fts", "DELETE FROM emoji_data"])
        XCTAssertFalse(Database.damaged(database))
        LimeInputController.load(seed: seed, directory: folder, queue: queue, failed: { XCTFail("not prepared") })
        let limit = Date().addingTimeInterval(20)
        while LimeInputController.database == nil || LimeInputController.preparing, Date() < limit {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        controller = LimeInputController()
    }

    override func tearDownWithError() throws {
        controller.commitComposition(host)
        controller.hidePalettes()
        controller = nil
        LimeInputController.secureInput = secureInput
        queue.sync {}
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        for key in keys { UserDefaults.standard.set(saved[key] ?? nil, forKey: key) }
        Preferences.availableMethods = available
        LimeInputController.database = nil
        LimeInputController.seed = nil
        LimeInputController.resetModes()
        try super.tearDownWithError()
    }

    @discardableResult
    private func press(_ code: Int, _ characters: String, _ flags: NSEvent.ModifierFlags = []) throws -> Bool {
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
            timestamp: 0, windowNumber: 0, context: nil, characters: characters,
            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: UInt16(code)))
        return controller.handle(event, client: host)
    }

    private func code(_ last: Int, _ character: String) throws {
        for _ in 0..<3 { try press(kVK_ANSI_Z, "z") }
        try press(last, character)
        try press(kVK_Space, " ")
    }

    private func shown(_ text: String) -> Bool {
        NSApp.windows.contains { window in
            window.isVisible && window.contentView?.subviews.contains { ($0 as? NSTextField)?.stringValue == text } == true
        }
    }

    private func appears(_ text: String, within seconds: Double) -> Bool {
        let limit = Date().addingTimeInterval(seconds)
        while !shown(text), Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        return shown(text)
    }

    private func shift(_ code: Int, down: Bool) throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .flagsChanged, location: .zero,
            modifierFlags: down ? [.shift] : [], timestamp: 0, windowNumber: 0, context: nil, characters: "",
            charactersIgnoringModifiers: "", isARepeat: false, keyCode: UInt16(code)))
        XCTAssertFalse(controller.handle(event, client: host))
    }

    private func tap(_ code: Int) throws {
        try shift(code, down: true)
        try shift(code, down: false)
    }

    /// On by default. The stored row of an earlier build does not turn the window off.
    func testEitherShiftSwitchesBothWaysAndShowsTheMode() throws {
        let since = LimeInputController.pressedSince
        defer { LimeInputController.pressedSince = since }
        LimeInputController.pressedSince = { _ in false }
        UserDefaults.standard.set(false, forKey: "showNotifyDesktop-cj")
        for code in [kVK_Shift, kVK_RightShift] {
            try tap(code)
            XCTAssertTrue(shown("英數"))
            XCTAssertFalse(try press(kVK_ANSI_A, "a"))
            try tap(code)
            XCTAssertTrue(shown("中文"))
        }
        let shiftEvents = Int(NSEvent.EventTypeMask.flagsChanged.rawValue)
        XCTAssertNotEqual(controller.recognizedEvents(host) & shiftEvents, 0)
    }

    func testShiftSwitchOffNeitherSwitchesNorShowsTheWindowForItsMethodOnly() throws {
        let since = LimeInputController.pressedSince
        defer { LimeInputController.pressedSince = since }
        LimeInputController.pressedSince = { _ in false }
        UserDefaults.standard.set(false, forKey: "shiftSwitchesEnglish-cj")
        try tap(kVK_Shift)
        XCTAssertFalse(shown("英數"))
        // Control+Space still switches. The window does not show.
        try press(kVK_Space, " ", [.control])
        XCTAssertFalse(shown("英數"))
        XCTAssertFalse(try press(kVK_ANSI_A, "a"))
        XCTAssertTrue(Preferences.options(from: .standard, for: .phonetic).shiftSwitches)
    }

    func testShiftWithAKeyOrAClickDoesNotSwitch() throws {
        let since = LimeInputController.pressedSince
        defer { LimeInputController.pressedSince = since }
        LimeInputController.pressedSince = { _ in false }
        try shift(kVK_Shift, down: true)
        _ = try press(kVK_ANSI_A, "A", [.shift])
        try shift(kVK_Shift, down: false)
        XCTAssertFalse(shown("英數"))
        // A click, or a key that does not come to LIME.
        LimeInputController.pressedSince = { _ in true }
        try tap(kVK_Shift)
        XCTAssertFalse(shown("英數"))
    }

    private func click(in window: NSWindow) throws {
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 5, y: 5),
            modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        NSApp.postEvent(event, atStart: true)
        let next = NSApp.nextEvent(matching: .leftMouseDown, until: Date().addingTimeInterval(1), inMode: .default,
                                   dequeue: true)
        NSApp.sendEvent(try XCTUnwrap(next))
    }

    func testAClickOutsideClosesTheModeNotice() throws {
        let other = NSWindow(contentRect: NSRect(x: 50, y: 50, width: 80, height: 80), styleMask: [.borderless],
                             backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false
        other.orderFrontRegardless()
        defer { other.orderOut(nil) }
        try press(kVK_Space, " ", [.control])
        XCTAssertTrue(shown("英數"))
        try click(in: other)
        XCTAssertFalse(shown("英數"))
        // An error notice is not a window that a click closes.
        try press(kVK_Space, " ", [.control])
        try code(kVK_ANSI_V, "v")
        try click(in: other)
        XCTAssertTrue(shown("錯誤組字"))
    }

    func testAFocusShowsTheModeHalfASecondLater() throws {
        // macOS makes each controller for a server. activateServer of one without a server does not return.
        let server = try XCTUnwrap(IMKServer(name: "LimeTests_" + UUID().uuidString,
                                             bundleIdentifier: "org.limeime.tests.notices"))
        controller = try XCTUnwrap(LimeInputController(server: server, delegate: nil, client: nil))
        controller.activateServer(host)
        XCTAssertFalse(shown("中文"))
        XCTAssertTrue(appears("中文", within: 2))
    }

    func testThePauseAfterAKeyShowsTheModeAgain() throws {
        try press(kVK_ANSI_Z, "z")
        XCTAssertFalse(shown("中文"))
        XCTAssertTrue(appears("中文", within: 5))
    }

    private func shownPart(_ part: String) -> Bool {
        NSApp.windows.contains { window in
            window.isVisible && window.contentView?.subviews.contains {
                ($0 as? NSTextField)?.stringValue.contains(part) == true
            } == true
        }
    }

    func testThePauseDoesNotReplaceTheCodesOfAWord() throws {
        UserDefaults.standard.set("phonetic", forKey: "reverseLookup-cj")
        try press(kVK_ANSI_O, "o")
        try press(kVK_ANSI_N, "n")
        try press(kVK_ANSI_F, "f")
        try press(kVK_Space, " ")
        try press(kVK_ANSI_1, "1")
        XCTAssertEqual(host.text, "你")
        XCTAssertTrue(shownPart("ㄋㄧˇ"))
        // The 中英 window is due 3 s after the last key.
        RunLoop.main.run(until: Date().addingTimeInterval(3.6))
        XCTAssertTrue(shownPart("ㄋㄧˇ"), "the codes stay")
        XCTAssertFalse(shown("中文"))
        // The next key closes the codes, and the window comes again after its pause.
        try press(kVK_ANSI_Z, "z")
        XCTAssertTrue(appears("中文", within: 5))
    }

    func testAChangedSettingAppliesInTheOpenApplication() throws {
        try code(kVK_ANSI_V, "v")
        XCTAssertTrue(shown("錯誤組字"))
        UserDefaults.standard.set(false, forKey: "doBeepNotify-cj")
        try code(kVK_ANSI_V, "v")
        XCTAssertFalse(shown("錯誤組字"))

        try code(kVK_ANSI_X, "x")
        try press(kVK_ANSI_3, "3")
        XCTAssertEqual(host.text, "", "two words and no emoji")
        try press(kVK_Escape, "\u{1B}")
        UserDefaults.standard.set(true, forKey: "emojiCandidate-cj")
        try code(kVK_ANSI_X, "x")
        try press(kVK_ANSI_3, "3")
        XCTAssertTrue(isEmoji(host.text), "from the installed database: \(host.text)")
    }
}
