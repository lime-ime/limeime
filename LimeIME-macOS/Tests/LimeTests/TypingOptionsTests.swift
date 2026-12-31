import XCTest
@testable import LIME
@testable import LimeMacCore

/// The typing options of DIME 2 per method. The keys are written out, so these tests also build without the options.
final class TypingOptionsTests: Fixture {
    private let suite = "org.limeime.tests.typing." + UUID().uuidString
    private var defaults: UserDefaults!
    private var available: [InputMethod] = []
    private let client = FakeClient()

    override func setUpWithError() throws {
        try super.setUpWithError()
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        available = Preferences.availableMethods
        Preferences.availableMethods = InputMethod.allCases
    }

    override func tearDownWithError() throws {
        Preferences.availableMethods = available
        defaults.removePersistentDomain(forName: suite)
        try super.tearDownWithError()
    }

    private func document(_ method: String) -> Document {
        defaults.set(method, forKey: "method")
        client.text = ""
        client.marked = ""
        return Document(model: model, next: nil, options: Preferences.options(from: defaults)) { _ in }
    }

    private func array40() { defaults.set(ArrayScope.array40.rawValue, forKey: "arrayExtensions") }

    private func type(_ keys: String, _ doc: Document) {
        for key in keys {
            XCTAssertTrue(doc.handle(key == " " ? .space : .character(key), client: client), "key \(key)")
        }
    }

    /// The number of typed codes that the reading shows.
    /// 行列 shows each code as two characters and puts a space between the codes. The others show one.
    private var reading: Int {
        if defaults.string(forKey: "method") == "array" { return client.marked.split(separator: " ").count }
        return client.marked.count
    }

    func testTheMaximumLengthBelongsTo倉頡And大易() {
        for method in ["cj", "dayi"] {
            defaults.set(2, forKey: "maxCodes-\(method)")
            let doc = document(method)
            type("ab", doc)
            XCTAssertEqual(reading, 2, method)
            type("c", doc)
            XCTAssertEqual(reading, 0, "\(method): the rejected code is cleared")
            defaults.removeObject(forKey: "maxCodes-\(method)")
        }
        // Another method's value changes nothing, and 行列 has no such setting.
        defaults.set(2, forKey: "maxCodes-cj")
        defaults.set(2, forKey: "maxCodes-array")
        for method in ["dayi", "array"] {
            let doc = document(method)
            type("abc", doc)
            XCTAssertEqual(reading, 3, method)
        }
    }

    func testAKeyPastTheDefaultLimitClearsTheCode() {
        for (method, limit) in [("cj", 5), ("dayi", 4), ("array", 5)] {
            let doc = document(method)
            type(String(repeating: "a", count: limit), doc)
            XCTAssertEqual(reading, limit, method)
            type("a", doc)
            XCTAssertEqual(reading, 0, method)
        }
        array40()
        let doc = document("array")
        type("aaaaa", doc)
        XCTAssertEqual(reading, 5, "行列40 has the limit of 行列")
    }

    func testAFailedCodeStaysWhenClearingIsOff() {
        for (method, code) in [("cj", "zzz "), ("dayi", "jjj "), ("array", "zzz ")] {
            defaults.set(false, forKey: "clearOnBeep-\(method)")
            let doc = document(method)
            type(code, doc)
            XCTAssertEqual(reading, 3, method)
            defaults.removeObject(forKey: "clearOnBeep-\(method)")
            let cleared = document(method)
            type(code, cleared)
            XCTAssertEqual(reading, 0, method)
        }
        // The key that is too many is dropped, and the code stays.
        defaults.set(false, forKey: "clearOnBeep-dayi")
        let doc = document("dayi")
        type("aaaaa", doc)
        XCTAssertEqual(reading, 4)
    }

    func testAnEmptyPlaceOfTheShortCodesClearsTheCode() {
        let doc = document("array")
        type(",,2", doc)
        XCTAssertEqual(reading, 0)
        XCTAssertNil(doc.page)
        defaults.set(false, forKey: "clearOnBeep-array")
        let kept = document("array")
        type(",,2", kept)
        XCTAssertEqual(reading, 2)
        XCTAssertNotNil(kept.page)
    }

    func testWithout注音標點符號TheApplicationGetsTheKey() {
        for key in "<`" {
            // Another method's value changes nothing.
            defaults.set(false, forKey: "phoneticPunctuation-cj")
            let on = document("phonetic")
            XCTAssertTrue(on.handle(.character(key), client: client))
            XCTAssertNotNil(on.page)
            defaults.set(false, forKey: "phoneticPunctuation-phonetic")
            let off = document("phonetic")
            XCTAssertFalse(off.handle(.character(key), client: client), String(key))
            XCTAssertNil(off.page)
            defaults.removeObject(forKey: "phoneticPunctuation-phonetic")
        }
    }

    func test倚天鍵盤TypesItsOwnKeys() throws {
        defaults.set(1, forKey: "phoneticKeyboardLayout-phonetic")
        let doc = document("phonetic")
        type("ne3", doc)
        XCTAssertTrue(try XCTUnwrap(doc.page).words.contains("你"))
        XCTAssertEqual(client.marked, "ㄋㄧˇ")
        // 倚天 has its own symbol under this key.
        let symbol = document("phonetic")
        type("\"", symbol)
        XCTAssertEqual(client.text, "、")
    }

    func testFourCodesOf行列40AreSentAtOnce() {
        array40()
        for selection in ["manual", "smart"] {
            defaults.set(selection, forKey: "selectionMode-array")
            defaults.removeObject(forKey: "arrayAutoCommit-array")
            let off = document("array")
            type(",,dd", off)
            XCTAssertTrue(client.text.isEmpty, selection)
            defaults.set(true, forKey: "arrayAutoCommit-array")
            let on = document("array")
            type(",,dd", on)
            XCTAssertEqual(client.text, "剡", selection)
        }
    }

    func testTheListFollowsTheTypingWhenTheOptionIsOn() throws {
        for (method, key) in [("phonetic", "s"), ("cj", "a"), ("dayi", "e")] {
            let off = document(method)
            type(key, off)
            XCTAssertNil(off.page, method)
            defaults.set(true, forKey: "autoCompose-\(method)")
            let on = document(method)
            type(key, on)
            XCTAssertNotNil(on.page, method)
        }
        // 智慧選字 pauses it.
        defaults.set("smart", forKey: "selectionMode-cj")
        let smart = document("cj")
        type("a", smart)
        XCTAssertNil(smart.page)
    }

    func testSpaceAndTheSelectorsTakeFromTheListOfTheTyping() throws {
        defaults.set(true, forKey: "autoCompose-cj")
        let doc = document("cj")
        type("a", doc)
        let words = try XCTUnwrap(doc.page).words
        XCTAssertEqual(words.first, "日")
        type("3", doc)
        XCTAssertEqual(client.text, words[2])

        defaults.set(true, forKey: "autoCompose-dayi")
        let dayi = document("dayi")
        type("e", dayi)
        let second = try XCTUnwrap(dayi.page).words[1]
        XCTAssertTrue(dayi.handle(.dayiAddress(.quote), client: client))
        XCTAssertEqual(client.text, second)
    }

    func testTheDigitsOf注音StayKeysWithTheList() throws {
        defaults.set(true, forKey: "autoCompose-phonetic")
        let doc = document("phonetic")
        type("s", doc)
        XCTAssertNotNil(doc.page)
        type("u3", doc)
        XCTAssertTrue(try XCTUnwrap(doc.page).words.contains("你"))
        XCTAssertTrue(client.text.isEmpty)
    }

    func test行列40ListsWhileTypingUnlessTurnedOff() throws {
        array40()
        let doc = document("array")
        type(",,d", doc)
        XCTAssertTrue(doc.handle(.right, client: client))
        let page = try XCTUnwrap(doc.page)
        let word = page.words[page.selected]
        type(" ", doc)
        XCTAssertEqual(client.text, word)

        defaults.set(false, forKey: "autoCompose-array")
        let off = document("array")
        type(",,d", off)
        XCTAssertNil(off.page)
        defaults.removeObject(forKey: "autoCompose-array")
        defaults.set("smart", forKey: "selectionMode-array")
        let smart = document("array")
        type(",,d", smart)
        XCTAssertNil(smart.page)
        // 行列30 always lists.
        defaults.removeObject(forKey: "selectionMode-array")
        defaults.set(ArrayScope.extA.rawValue, forKey: "arrayExtensions")
        defaults.set(false, forKey: "autoCompose-array")
        let thirty = document("array")
        type(",,", thirty)
        XCTAssertNotNil(thirty.page)
    }

    func testTheListOfTheTypingPreselects() throws {
        XCTAssertTrue(Learning(pick: Learning.Pick(before: "梧", word: "曰")).write(to: model))
        client.precedingText = "梧"
        defaults.set("preselect", forKey: "selectionMode-cj")
        defaults.set(true, forKey: "autoCompose-cj")
        let doc = document("cj")
        type("a", doc)
        let page = try XCTUnwrap(doc.page)
        XCTAssertEqual(page.words[page.selected], "曰")
    }
}
