import XCTest
@testable import LIME
@testable import LimeMacCore

/// 字集查詢範圍 of DIME 2 for 注音, 倉頡 and 大易. The keys are written out, so these tests also build without it.
/// They add rows of each character class to the private database and type their codes.
final class CharsetTests: Fixture {
    private let suite = "org.limeime.tests.charset." + UUID().uuidString
    private var defaults: UserDefaults!
    private var available: [InputMethod] = []
    private let client = FakeClient()
    private var notices: [String] = []
    private let hidden = "此碼的字不在字集查詢範圍內"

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

    private func add(_ table: String, _ code: String, _ words: [String]) throws {
        for word in words {
            _ = try Database.sql(database, ["INSERT INTO \(table)(code,word,score,basescore) VALUES('\(code)','\(word)',0,0)"])
        }
        model = try Model(file: database)
    }

    private func document(_ method: String) -> Document {
        defaults.set(method, forKey: "method")
        client.text = ""
        client.marked = ""
        notices = []
        let doc = Document(model: model, next: nil, options: Preferences.options(from: defaults)) { _ in }
        doc.notice = { [weak self] in self?.notices.append($0) }
        return doc
    }

    private func type(_ keys: String, _ doc: Document) {
        for key in keys {
            XCTAssertTrue(doc.handle(key == " " ? .space : .character(key), client: client), "key \(key)")
        }
    }

    /// A Swift String takes U+F900 for U+8C48. Compare the code points.
    private func points(_ words: [String]) -> [String] {
        words.map { $0.unicodeScalars.map { String(format: "%04X", $0.value) }.joined(separator: " ") }
    }

    private func listed(_ method: String, _ keys: String) -> [String] {
        let doc = document(method)
        type(keys, doc)
        return points(doc.page?.words ?? [])
    }

    // 倉頡 and 大易 (CMemoryFile::KeepsValue).

    /// 明, the Big5 extension 碁 墻, the compatibility ideograph of Big5, symbols, numbers, BMP and plane 1 emoji,
    /// and a phrase that starts with Ext-A.
    private let kept = ["明", "碁", "墻", "\u{FA0C}", "，", "★", "⌘", "①", "Ⅺ", "⅓", "⌚", "😀", "㐀好"]
    /// Ext-A, a unified ideograph and a compatibility ideograph outside Big5, 〇, kana, Cyrillic, Hangul,
    /// and planes 2 and 3.
    private let dropped = ["㐀", "喆", "\u{F900}", "〇", "あ", "ア", "а", "한", "𠀀", "\u{30000}"]

    func test倉頡完整字集IsTheDefaultAndListsEveryCharacter() throws {
        try add("cj", "zzzz", kept + dropped)
        XCTAssertEqual(listed("cj", "zzzz "), points(kept + dropped))
        // A value outside the list is the default, as in DIME 2.
        defaults.set(7, forKey: "charsetScope-cj")
        XCTAssertEqual(listed("cj", "zzzz "), points(kept + dropped))
    }

    func test倉頡Big5TestsEachCharacterClassAsDIME() throws {
        try add("cj", "zzzz", kept + dropped)
        defaults.set(1, forKey: "charsetScope-cj")
        XCTAssertEqual(listed("cj", "zzzz "), points(kept))
        // Each method has its own value.
        defaults.set(1, forKey: "charsetScope-dayi")
        defaults.set(0, forKey: "charsetScope-cj")
        XCTAssertEqual(listed("cj", "zzzz "), points(kept + dropped))
    }

    func testACodeWithOnlyHiddenWordsSaysSo() throws {
        try add("cj", "zzzx", ["㐀"])
        defaults.set(1, forKey: "charsetScope-cj")
        let doc = document("cj")
        type("zzzx ", doc)
        XCTAssertEqual(client.text, "")
        XCTAssertEqual(notices, [hidden])
        type("zzzv ", doc)
        XCTAssertEqual(notices, [hidden, "錯誤組字"])
    }

    func testTheOnlyWordInTheScopeIsSent() throws {
        try add("cj", "zzzx", ["㐀", "明"])
        defaults.set(1, forKey: "charsetScope-cj")
        type("zzzx ", document("cj"))
        XCTAssertEqual(client.text, "明")
    }

    func testWildcardListsKeepTheirCodes() throws {
        try add("cj", "qqza", ["㐀"])
        try add("cj", "qqzb", ["明"])
        try add("cj", "qqzc", ["朋"])
        defaults.set(1, forKey: "charsetScope-cj")
        let doc = document("cj")
        type("qqz? ", doc)
        XCTAssertEqual(doc.page?.words, ["明", "朋"])
        type("2", doc)
        XCTAssertEqual(client.text, "朋")
        XCTAssertEqual(notices, ["手手重金"])
    }

    func test打字時同步組字ListsOnlyTheScope() throws {
        try add("cj", "qqz", ["㐀", "明"])
        try add("cj", "qqza", ["喆", "朋"])
        defaults.set(true, forKey: "autoCompose-cj")
        defaults.set(1, forKey: "charsetScope-cj")
        XCTAssertEqual(listed("cj", "qqz"), points(["明", "朋"]))
    }

    func test智慧選字ListsOnlyTheScope() throws {
        try add("cj", "zzzz", ["㐀", "明", "朋"])
        defaults.set("smart", forKey: "selectionMode-cj")
        defaults.set(1, forKey: "charsetScope-cj")
        let doc = document("cj")
        type("zzzz ", doc)
        XCTAssertEqual(client.marked, "明")
        XCTAssertTrue(doc.handle(.down, client: client))
        XCTAssertEqual(doc.page?.words, ["明", "朋"])
    }

    /// 彞 is the only character of the 大易 table that is outside Big5.
    func test大易二碼模式ListsOnlyTheScope() throws {
        defaults.set(true, forKey: "dayiTwoCode-dayi")
        XCTAssertTrue(listed("dayi", "nu").contains("5F5E"), "完整字集")
        defaults.set(1, forKey: "charsetScope-dayi")
        let words = listed("dayi", "nu")
        XCTAssertFalse(words.isEmpty)
        XCTAssertFalse(words.contains("5F5E"))
    }

    // 注音 (CPhoneticFile::Keeps).

    private let allScopes = ["明", "碁", "\u{FA0C}", "ㄅ", "ˇ", "好㐀"]
    private let fromExtA = ["㐀", "喆", "〇", "㐀好"]
    /// Outside Big5 and the blocks of Ext-A: compatibility ideograph, kana, symbols of Big5 below A440, emoji, plane 2.
    private let onlyAll = ["\u{F900}", "あ", "，", "★", "①", "😀", "𠀀"]

    func test注音HasThreeScopesAndBig5IsTheDefault() throws {
        let words = allScopes + fromExtA + onlyAll
        try add("phonetic", "qm7", words)
        XCTAssertEqual(listed("phonetic", "qm7"), points(allScopes))
        defaults.set(1, forKey: "charsetScope-phonetic")
        XCTAssertEqual(listed("phonetic", "qm7"), points(allScopes + fromExtA))
        defaults.set(2, forKey: "charsetScope-phonetic")
        XCTAssertEqual(listed("phonetic", "qm7"), points(words))
    }

    /// 陰 under ㄢ is a reading that 1.3 of DIME did not have (PhoneticNewReadings.h). 安 is an old one.
    func testNewReadingsAreOnlyHiddenFrom手動選字And聯想預選OfBig5() {
        for mode in ["manual", "preselect"] {
            defaults.set(mode, forKey: "selectionMode-phonetic")
            let words = listed("phonetic", "0 ")
            XCTAssertTrue(words.contains("5B89"), mode)
            XCTAssertFalse(words.contains("9670"), mode)
        }
        defaults.set(1, forKey: "charsetScope-phonetic")
        XCTAssertTrue(listed("phonetic", "0 ").contains("9670"), "Unicode ExtA")
        defaults.set(0, forKey: "charsetScope-phonetic")
        defaults.set("smart", forKey: "selectionMode-phonetic")
        let doc = document("phonetic")
        type("0 ", doc)
        XCTAssertTrue(doc.handle(.down, client: client))
        XCTAssertEqual(doc.page?.words.contains("陰"), true, "智慧選字")
    }

    func test注音SymbolsAreNotFiltered() {
        XCTAssertEqual(listed("phonetic", "`").count, 1129)
    }

    // What the setting does not change.

    func test行列HasItsOwnScope() {
        let before = listed("array", "w")
        defaults.set(1, forKey: "charsetScope-array")
        XCTAssertEqual(listed("array", "w"), before)
    }

    /// 反查輸入字根 of 注音 takes the scope number of the current method (ReverseConversionProvider.cpp), so with
    /// 倉頡 完整字集 it looks up only Big5 characters. Other sources are not filtered.
    func test反查OfAnotherMethodFollowsDIME() throws {
        try add("cj", "zzzx", ["㐀"])
        try add("cj", "zzzv", ["明"])
        defaults.set("phonetic", forKey: "reverseLookup-cj")
        type("zzzv ", document("cj"))
        XCTAssertEqual(notices.count, 1)
        type("zzzx ", document("cj"))
        XCTAssertEqual(client.text, "㐀")
        XCTAssertEqual(notices, [])
        defaults.set("cj", forKey: "reverseLookup-phonetic")
        try add("phonetic", "qm7", ["明"])
        type("qm7", document("phonetic"))
        XCTAssertEqual(notices.count, 1)
    }
}
