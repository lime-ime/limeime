import Carbon
import XCTest
import LimeCoreC
@testable import LIME
@testable import LimeMacCore

/// 大易二碼模式 and 即時選字, with the vectors of DayiTwoCodeTest.cpp of DIME 2.
/// The settings and keys are written out, so these tests also build without the mode.
final class TwoCodeTests: Fixture {
    private let suite = "org.limeime.tests.twocode." + UUID().uuidString
    private var defaults: UserDefaults!
    private var available: [InputMethod] = []
    private let client = FakeClient()
    private var doc: Document!
    private var beeps = 0
    /// The selection keys of the candidates 1 to 10.
    private let keys = Array("'[]-\\\"{}_|")

    override func setUpWithError() throws {
        try super.setUpWithError()
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        available = Preferences.availableMethods
        Preferences.availableMethods = InputMethod.allCases
        defaults.set("dayi", forKey: "method")
        defaults.set(true, forKey: "dayiTwoCode-dayi")
        start()
    }

    override func tearDownWithError() throws {
        doc = nil
        Preferences.availableMethods = available
        defaults.removePersistentDomain(forName: suite)
        try super.tearDownWithError()
    }

    // MARK: - Helpers

    private func start() {
        client.text = ""
        client.marked = ""
        client.selection = NSRange()
        // The real learning, written to the database of the test.
        doc = Document(model: model, next: nil, options: Preferences.options(from: defaults))
        doc.beep = { [unowned self] in beeps += 1 }
    }

    private func live(_ on: Bool) {
        defaults.set(on, forKey: "dayiTwoCodeLiveList-dayi")
        start()
    }

    @discardableResult
    private func send(_ key: Key) -> Bool { doc.handle(key, client: client) }

    /// A key as the Mac reports it.
    @discardableResult
    private func press(_ code: Int, _ characters: String = "", _ modifiers: MacTypingEvent.Modifiers = []) -> Bool {
        send(MacTypingEvent.key(code: UInt16(code), characters: characters, modifiers: modifiers,
                                options: doc.options, suggestions: false))
    }

    @discardableResult
    private func type(_ text: String) -> Bool {
        var taken = true
        for character in text { taken = send(character == " " ? .space : .character(character)) && taken }
        return taken
    }

    private var value: String { client.marked }
    private var caret: Int { client.selection.location }
    private var shown: [String] {
        guard let page = doc.page else { return [] }
        return Array(page.words[page.range])
    }

    private func clear() {
        doc.discard()
        client.text = ""
    }

    private func sql(_ text: String) throws -> String { try Database.sql(database, [text]) ?? "" }

    /// The learned rows: context, word and number of uses.
    private func learned() throws -> [String] {
        let rows = try sql("SELECT group_concat(row, char(10)) FROM (SELECT context||'='||word||':'||userscore AS row " +
                           "FROM ngram WHERE userscore>0 ORDER BY 1)")
        return rows.isEmpty ? [] : rows.components(separatedBy: "\n")
    }

    private func forget() throws { _ = try sql("UPDATE ngram SET userscore=0") }

    /// A code of two letters with this number of characters.
    private func code(_ condition: String) throws -> String {
        try sql("SELECT a||b FROM (SELECT substr(code,1,1) AS a, substr(code,-1) AS b, count(DISTINCT word) AS n FROM dayi " +
                "WHERE length(code)>1 AND substr(code,1,1) BETWEEN 'a' AND 'z' AND substr(code,-1) BETWEEN 'a' AND 'z' " +
                "GROUP BY a,b HAVING \(condition) ORDER BY a,b LIMIT 1)")
    }

    private let 大家 = "v m,"

    // MARK: - The 12 examples

    func testTwoKeysMakeOneCharacter() throws {
        XCTAssertTrue(type("a"))
        XCTAssertEqual(value, "人")
        type("t")
        XCTAssertEqual(value, "你")
        type("l")
        XCTAssertEqual(value, "你女")
        type("g")
        XCTAssertEqual(value, "你好")
        XCTAssertTrue(client.text.isEmpty)
        XCTAssertTrue(send(.enter))
        XCTAssertEqual(client.text, "你好")
        XCTAssertEqual(value, "")
        XCTAssertFalse(doc.active)
    }

    func testOneKeyAndSpaceMakeOneCharacter() {
        type("a ")
        XCTAssertEqual(value, "人")
        type("t")
        XCTAssertEqual(value.count, 2)
        XCTAssertTrue(value.hasPrefix("人"))
    }

    func testSpaceAddsABlank() {
        XCTAssertFalse(send(.space))
        XCTAssertFalse(doc.active)
        type("atlg ")
        XCTAssertEqual(value, "你好 ")
        send(.enter)
        XCTAssertEqual(client.text, "你好 ")
        XCTAssertFalse(send(.enter))
    }

    func testAnOpenCodeOnlyGivesASound() {
        type("atlga")
        let text = value, list = shown
        XCTAssertFalse(list.isEmpty)
        for key: Key in [.enter, .up, .down, .left, .right, .home, .end, .delete, .pageUp, .pageDown] {
            let before = beeps
            XCTAssertTrue(send(key), "\(key)")
            XCTAssertEqual(beeps, before + 1, "\(key)")
        }
        for (code, character) in [(kVK_ANSI_Keypad1, "1"), (kVK_ANSI_KeypadPlus, "+")] {
            let before = beeps
            XCTAssertTrue(press(code, character))
            XCTAssertEqual(beeps, before + 1, character)
        }
        for character in "'[]-\\\"{}_|!<A=" {
            let before = beeps
            XCTAssertTrue(type(String(character)))
            XCTAssertEqual(beeps, before + 1, String(character))
        }
        let before = beeps
        XCTAssertTrue(press(kVK_Tab, "\t"))
        XCTAssertEqual(beeps, before)
        XCTAssertEqual(value, text)
        XCTAssertEqual(shown, list)
        XCTAssertTrue(client.text.isEmpty)
    }

    func testEscapeAndBackspaceRemoveTheOpenCode() {
        type("at")
        for key: Key in [.escape, .backspace] {
            type("l")
            XCTAssertTrue(send(key))
            XCTAssertEqual(value, "你")
        }
        XCTAssertTrue(send(.escape))
        XCTAssertEqual(value, "你")
        clear()
        type("l")
        send(.backspace)
        XCTAssertEqual(value, "")
        XCTAssertFalse(doc.active)
        for key: Key in [.escape, .backspace, .delete] { XCTAssertFalse(send(key), "\(key)") }
        XCTAssertFalse(press(kVK_Tab, "\t"))
    }

    func testACodeWithoutCharacterIsCleared() {
        for clearing in [false, true] {
            // 錯誤組字時清除字根 has no effect on the mode.
            defaults.set(clearing, forKey: "clearOnBeep-dayi")
            start()
            var before = beeps
            type("at=a")
            XCTAssertEqual(value, "你")
            XCTAssertEqual(beeps, before + 1)
            clear()
            before = beeps
            type("=a")
            XCTAssertEqual(value, "")
            XCTAssertFalse(doc.active)
            XCTAssertEqual(beeps, before + 1)
        }
    }

    func testCapitalsAndPrintedKeys() {
        for character in "!<?*:" { XCTAssertFalse(type(String(character)), String(character)) }
        XCTAssertFalse(doc.active)
        XCTAssertTrue(type("A"))
        XCTAssertEqual(value, "A")
        type("!<?*:")
        XCTAssertEqual(value, "A!<?*:")
        send(.enter)
        XCTAssertEqual(client.text, "A!<?*:")
    }

    func testTheListIsVisibleAndSelects() throws {
        type(大家)
        let page = shown
        XCTAssertTrue((2...10).contains(page.count))
        XCTAssertEqual(page.first, "大家")
        XCTAssertEqual(doc.page?.keys, keys)
        XCTAssertEqual(page.map(\.count), page.map(\.count).sorted(by: >))
        type("'")
        XCTAssertEqual(value, "大家")
        for (i, key) in keys.enumerated() {
            clear()
            try forget()
            type("at")
            let page = shown
            guard i < page.count else { continue }
            type(String(key))
            XCTAssertEqual(value, page[i], String(key))
            XCTAssertFalse(shown.isEmpty)
        }
        // The digits of the keypad select too. A digit of the main keyboard is a code key.
        clear()
        try forget()
        type("at")
        let list = shown
        press(kVK_ANSI_Keypad2, "2")
        XCTAssertEqual(value, list.at(1))
        type("2")
        XCTAssertEqual(value, list.at(1) + "牛")
    }

    func testDownAndUpChangeThePage() throws {
        type(try code("n>20"))
        // The list opens at the selected character.
        while try XCTUnwrap(doc.page).selected >= 10 { send(.up) }
        let first = shown
        XCTAssertEqual(first.count, 10)
        XCTAssertTrue(send(.up))
        XCTAssertEqual(shown, first)
        send(.down)
        let second = shown
        XCTAssertNotEqual(second, first)
        // Shift and Caps Lock keep the page.
        press(kVK_DownArrow, "", .shift)
        press(kVK_DownArrow, "", .capsLock)
        press(kVK_UpArrow, "", .shift)
        XCTAssertEqual(shown, second)
        send(.pageUp)
        XCTAssertEqual(shown, first)
        // The last page goes to the first page.
        let count = try XCTUnwrap(doc.page).words.count
        for _ in 0..<(count + 9) / 10 { send(.down) }
        XCTAssertEqual(shown, first)
        send(.down)
        type("'")
        XCTAssertEqual(value, second.at(0))
    }

    func testAHiddenListOpensWithDown() {
        live(false)
        type("atlg")
        XCTAssertEqual(value, "你好")
        XCTAssertNil(doc.page)
        type("[")
        XCTAssertEqual(value, "你好「")
        XCTAssertTrue(send(.down)) // A mark has no list.
        XCTAssertNil(doc.page)
        type("at")
        press(kVK_PageDown) // The page keys do not open the list.
        XCTAssertNil(doc.page)
        send(.down)
        let page = shown, text = value
        XCTAssertGreaterThan(page.count, 1)
        for character in "aA! =" {
            XCTAssertTrue(type(String(character)))
            XCTAssertEqual(value, text, String(character))
        }
        XCTAssertEqual(shown, page)
        send(.escape)
        XCTAssertNil(doc.page)
        XCTAssertEqual(value, text)
        send(.down)
        XCTAssertEqual(shown, page)
        type("2") // A digit selects now.
        XCTAssertEqual(value, "你好「" + page.at(1))
        XCTAssertNil(doc.page)
        send(.enter)
        XCTAssertEqual(client.text, "你好「" + page.at(1))
    }

    func testASelectionIsLearnedAtOnce() throws {
        XCTAssertEqual(try learned(), [])
        type("atat")
        let page = shown
        XCTAssertGreaterThan(page.count, 2)
        type("[")
        XCTAssertEqual(try learned(), ["@#e/at=\(page.at(1)):1"])
        type("'")
        let last = String(value.suffix(1))
        XCTAssertNotEqual(last, page.at(1))
        XCTAssertEqual(try learned(), ["@#e/at=\(last):1"])
        send(.backspace)
        send(.backspace)
        XCTAssertFalse(doc.active)
        XCTAssertEqual(try learned(), ["@#e/at=\(last):1"])
    }

    func testReturnLearnsTheTextWithoutASelection() throws {
        type(大家)
        type(",mat")
        XCTAssertEqual(value, "大家，你")
        XCTAssertEqual(try learned(), [])
        send(.enter)
        XCTAssertEqual(try learned(), ["+#e/at=你:1", "+#e/v #e/m,=大家:1"])
        // A text that ends without Return is not learned.
        try forget()
        type("at")
        doc.finish(client)
        XCTAssertEqual(try learned(), [])
        // The selected part has its own rows. The other part has the rows of Return.
        clear()
        type("at,mlg")
        send(.home)
        let chosen = shown.at(1)
        type("[")
        send(.enter)
        XCTAssertEqual(try learned(), ["+#e/lg=好:1", "@#e/at=\(chosen):1"])
    }

    // MARK: - The keys of the other states

    /// The three cells that the trace of DIME 2 did not find: digits are code keys in each state.
    func testADigitIsACodeKey() {
        type("1")
        XCTAssertEqual(value, "言")
        type(" ")
        XCTAssertEqual(value, "言")
        type(".")
        type("8") // The second key of an open code.
        XCTAssertEqual(value.count, 2)
        type("1") // With text.
        XCTAssertEqual(value.count, 3)
        XCTAssertTrue(value.hasSuffix("言"))
        clear()
        XCTAssertFalse(press(kVK_ANSI_Keypad1, "1"))
        XCTAssertFalse(press(kVK_ANSI_KeypadMinus, "-"))
        XCTAssertFalse(doc.active)
    }

    func testTheListBelongsToTheCharacterAtTheCursor() {
        type("atlg")
        XCTAssertEqual(caret, 2)
        XCTAssertTrue(shown.contains("好"))
        XCTAssertEqual(client.activeUnit, NSRange(location: 1, length: 1))
        XCTAssertEqual(doc.correctionAnchor, 1)
        send(.left)
        XCTAssertEqual(caret, 1)
        XCTAssertTrue(shown.contains("好"))
        send(.left)
        XCTAssertEqual(caret, 0)
        XCTAssertTrue(shown.contains("你"))
        XCTAssertEqual(doc.correctionAnchor, 0)
        send(.left)
        XCTAssertEqual(caret, 0)
        send(.right)
        XCTAssertEqual(caret, 1)
        send(.home)
        XCTAssertEqual(caret, 0)
        send(.end)
        XCTAssertEqual(caret, 2)
        send(.home)
        type("a ")
        XCTAssertEqual(value, "人你好")
        XCTAssertEqual(caret, 1)
    }

    func testBackspaceAndDeleteAtTheCursor() {
        type("a atlg")
        XCTAssertEqual(value, "人你好")
        XCTAssertTrue(send(.delete))
        XCTAssertEqual(value, "人你好")
        send(.left)
        send(.backspace)
        XCTAssertEqual(value, "人好")
        XCTAssertEqual(caret, 1)
        send(.home)
        XCTAssertTrue(send(.backspace))
        XCTAssertEqual(value, "人好")
        send(.delete)
        XCTAssertEqual(value, "好")
        XCTAssertEqual(caret, 0)
        send(.delete)
        XCTAssertEqual(value, "")
        XCTAssertFalse(doc.active)
    }

    func testTabSetsAPhraseBoundary() {
        type(大家)
        send(.left)
        XCTAssertEqual(shown.first, "大家")
        XCTAssertTrue(press(kVK_Tab, "\t"))
        XCTAssertFalse(shown.contains("大家"))
        XCTAssertTrue(shown.contains("家"))
        press(kVK_Tab, "\t")
        XCTAssertEqual(shown.first, "大家")
    }

    func testASelectionKeepsTheInsertionPoint() throws {
        type("a " + 大家 + "at")
        XCTAssertEqual(value, "人大家你")
        send(.home)
        send(.right)
        let index = try XCTUnwrap(shown.firstIndex(of: "大家"))
        type(String(keys[index]))
        XCTAssertEqual(value, "人大家你")
        XCTAssertEqual(caret, 1)
        XCTAssertTrue(shown.contains("大家"))
        XCTAssertFalse(shown.contains("人大"))
        type("at")
        XCTAssertEqual(value, "人你大家你")
        XCTAssertEqual(caret, 2)
    }

    func testAMouseClickSelects() throws {
        type("at")
        let page = try XCTUnwrap(doc.page)
        doc.click(2, revision: page.revision, client: client)
        XCTAssertEqual(value, page.words.at(2))
        XCTAssertEqual(try learned(), ["@#e/at=\(page.words.at(2)):1"])
    }

    func testMarksByCodeAndByKey() {
        let marks = Array("，「」。：、（）？；")
        let codes = [",m", "rm", "tm", ".m", "=:", "mm", "wm", "em", "jm", "dm"]
        for on in [true, false] {
            live(on)
            for i in 0..<10 {
                type(codes[i])
                XCTAssertEqual(value, String(marks[i]), codes[i])
                clear()
                XCTAssertTrue(type(String(keys[i])))
                XCTAssertEqual(value, String(marks[i]), String(keys[i]))
                send(.enter)
                XCTAssertEqual(client.text, String(marks[i]))
                clear()
            }
        }
    }

    func testTheAddressKeySettingHasNoEffect() {
        for symbols in [false, true] {
            defaults.set(symbols, forKey: "dayi.addressSymbols")
            start()
            press(kVK_ANSI_LeftBracket, "[")
            XCTAssertEqual(value, "「")
            press(kVK_ANSI_Grave, "`")
            XCTAssertEqual(value, "「`")
            clear()
        }
    }

    func testTheLastPageHasOnlyItsOwnKeys() throws {
        type(try code("n>10 AND n<15"))
        if try XCTUnwrap(doc.page).selected < 10 { send(.down) }
        XCTAssertLessThan(shown.count, 5)
        let before = value
        type("|")
        XCTAssertEqual(value, before + "；")
    }

    func testAModifierKeyEndsTheTextAndKeypadKeysType() throws {
        XCTAssertFalse(press(kVK_ANSI_A, "a", .command))
        XCTAssertFalse(doc.active)
        type("at")
        XCTAssertFalse(press(kVK_ANSI_C, "c", .command))
        XCTAssertFalse(doc.active)
        XCTAssertEqual(client.text, "你")
        XCTAssertEqual(try learned(), [])
        type("at")
        XCTAssertTrue(press(kVK_ANSI_KeypadMinus, "-"))
        XCTAssertEqual(value, "你-")
        XCTAssertNil(doc.page) // A mark has no list.
        XCTAssertTrue(press(kVK_ANSI_Keypad1, "1"))
        XCTAssertEqual(value, "你-1")
    }

    func testALongTextSendsTheFirstPart() {
        var wanted = ""
        for _ in 0..<12 {
            type("atlg")
            wanted += "你好"
            XCTAssertEqual(client.text + value, wanted)
            XCTAssertLessThanOrEqual(value.count, 9)
        }
        send(.enter)
        XCTAssertEqual(client.text, wanted)
    }

    // MARK: - Learning, privacy, and the database

    func testASelectedPhraseIsForAllModes() throws {
        type(大家)
        type("'")
        send(.enter)
        let rows = try learned()
        XCTAssertTrue(rows.contains("=大家:1"), "\(rows)")
    }

    func testSentTextIsOnlyForThisMode() throws {
        for _ in 0..<3 {
            type("atlg")
            send(.enter)
        }
        let rows = try learned()
        XCTAssertFalse(rows.isEmpty)
        XCTAssertTrue(rows.allSatisfy { $0.hasPrefix("+#e/") }, "\(rows)")
    }

    func testAPasswordFieldTakesNoKeyAndLearnsNothing() throws {
        type("atat")
        client.isSecure = true
        let inserted = client.text
        XCTAssertFalse(send(.enter))
        XCTAssertFalse(send(.character("a")))
        XCTAssertEqual(client.text, inserted)
        XCTAssertFalse(doc.active)
        XCTAssertNil(doc.page)
        XCTAssertEqual(try learned(), [])
    }

    private func table() throws -> String {
        try sql("SELECT group_concat(row, char(10)) FROM (SELECT _id||'|'||code||'|'||coalesce(code3r,'-')||'|'||word||'|'||" +
                "score||'|'||basescore AS row FROM dayi ORDER BY _id)") +
            sql("SELECT group_concat(sql, ';') FROM sqlite_master WHERE tbl_name='dayi'")
    }

    func testTypingChangesNothingInTheTable() throws {
        let before = try table()
        type("atlg'")
        send(.enter)
        XCTAssertEqual(client.text.count, 2)
        XCTAssertEqual(try table(), before)
    }

    /// The column code3r that lime-core fills and the rows in memory give the same lists.
    func testTheColumnOfTheCoreAndTheRowsInMemoryGiveTheSameList() throws {
        let codes = ["at", "lg", "a ", ",m", ".8", "v "]
        let lists = { () -> [[String]] in
            codes.map { code -> [String] in
                self.clear()
                self.type(code)
                return self.doc.page?.words ?? [self.value]
            }
        }
        let memory = lists()
        XCTAssertGreaterThan(memory[0].count, 1)

        // lime-core takes a new table only if the old one is empty. The rows go in the order of the list.
        let rows = try sql("SELECT group_concat(row, char(10)) FROM (SELECT code||char(9)||word AS row FROM dayi " +
                           "ORDER BY coalesce(basescore,0) DESC,_id)").components(separatedBy: "\n")
            .map { $0.components(separatedBy: "\t") }
        _ = try sql("DELETE FROM dayi")
        let units = Array(rows.flatMap { $0 }.joined().utf16)
        let version = Array("dime-dayi-2-test".utf16)
        let status = units.withUnsafeBufferPointer { storage -> Int32 in
            var offset = 0
            let pairs = rows.map { row -> LimeDeskPair in
                let code = row[0].utf16.count, word = row[1].utf16.count
                defer { offset += code + word }
                return LimeDeskPair(context: LimeDeskText(data: storage.baseAddress! + offset, size: code),
                                    word: LimeDeskText(data: storage.baseAddress! + offset + code, size: word))
            }
            return version.withUnsafeBufferPointer {
                lime_model_dayi_store(model.handle, LimeDeskText(data: $0.baseAddress, size: $0.count), nil, 0,
                                      pairs, pairs.count, pairs.count)
            }
        }
        XCTAssertEqual(status, 1)
        XCTAssertEqual(try sql("SELECT count(*) FROM dayi WHERE code3r IS NULL"), "0")
        start()
        XCTAssertEqual(lists(), memory)
        // Only the column can give this code, so the column is what the mode reads.
        _ = try sql("UPDATE dayi SET code3r='zz' WHERE word='資'")
        start()
        type("zz")
        XCTAssertEqual(value, "資")
    }

    // MARK: - Settings

    func testTheModeIsOffAndTheListIsOnByDefault() {
        type("atlg")
        XCTAssertNotNil(doc.page) // 即時選字
        defaults.removeObject(forKey: "dayiTwoCode-dayi")
        start()
        type("atlg")
        XCTAssertEqual(value.count, 4) // Four codes of one character.
        XCTAssertNil(doc.page)
    }

    func testTheSettingsBelongTo大易() {
        for method in ["cj", "array", "phonetic"] {
            defaults.set(true, forKey: "dayiTwoCode-\(method)")
            defaults.set(method, forKey: "method")
            start()
            type("a")
            XCTAssertNotEqual(value, "人", method)
        }
        defaults.set("dayi", forKey: "method")
        defaults.removeObject(forKey: "dayiTwoCode-dayi")
        start()
        type("at")
        XCTAssertEqual(value.count, 2)
    }

    /// The options that the mode hides have no effect on it.
    func testTheHiddenOptionsHaveNoEffect() {
        let hidden: [(String, Any)] = [("selectionMode-dayi", "smart"), ("autoCompose-dayi", true),
                                       ("suggestNextWords-dayi", true), ("maxCodes-dayi", 1),
                                       ("arrowKeyPages-dayi", false), ("spaceAsPageDown-dayi", true),
                                       ("clearOnBeep-dayi", false), ("dayi.addressSymbols", true)]
        for (key, setting) in hidden {
            defaults.set(setting, forKey: key)
            start()
            type("atlg ")
            XCTAssertEqual(value, "你好 ", key)
            send(.enter)
            XCTAssertEqual(client.text, "你好 ", key)
            XCTAssertNil(doc.page, key)
            defaults.removeObject(forKey: key)
        }
    }
}

private extension Array where Element == String {
    /// A missing candidate fails the test instead of stopping the run.
    func at(_ index: Int) -> String { indices.contains(index) ? self[index] : "(no candidate \(index))" }
}
