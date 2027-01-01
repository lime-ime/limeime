import XCTest
import AppKit
@testable import LIME
@testable import LimeMacCore
@testable import CandidateUI

/// The lookup options of DIME 2 per method. The keys are written out, so these tests also build without the options.
final class LookupOptionsTests: Fixture {
    private let suite = "org.limeime.tests.lookup." + UUID().uuidString
    private var defaults: UserDefaults!
    private var available: [InputMethod] = []
    private let client = FakeClient()
    private var notices: [String] = []
    private var beeps = 0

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
        notices = []
        beeps = 0
        let doc = Document(model: model, next: nil, options: Preferences.options(from: defaults)) { _ in }
        doc.notice = { [weak self] in self?.notices.append($0) }
        doc.beep = { [weak self] in self?.beeps += 1 }
        return doc
    }

    private func type(_ keys: String, _ doc: Document) {
        for key in keys {
            XCTAssertTrue(doc.handle(key == " " ? .space : .character(key), client: client), "key \(key)")
        }
    }

    /// 大 has the 特別碼 ak. It is the second word of the full code z.
    private let hint = "特別碼  1- 8-"

    func test特別碼提示IsOnByDefaultAndCanBeOff() {
        type("z 2", document("array"))
        XCTAssertEqual(client.text, "大")
        XCTAssertEqual(notices, [hint])
        // Another method's value changes nothing.
        defaults.set(false, forKey: "arrayNotifySP-cj")
        type("z 2", document("array"))
        XCTAssertEqual(notices.count, 1)
        defaults.set(false, forKey: "arrayNotifySP-array")
        type("z 2", document("array"))
        XCTAssertEqual(client.text, "大")
        XCTAssertEqual(notices, [])
    }

    func testNoHintForTheTyped特別碼() {
        type("ak ", document("array"))
        XCTAssertEqual(client.text, "大")
        XCTAssertEqual(notices, [])
    }

    func test僅接受輸入特別碼RejectsTheFullCode() throws {
        type("z 2", document("array"))
        XCTAssertEqual(client.text, "大", "off by default")
        for notify in [true, false] {
            defaults.set(true, forKey: "arrayForceSP-array")
            defaults.set(notify, forKey: "arrayNotifySP-array")
            let doc = document("array")
            type("z 2", doc)
            XCTAssertEqual(client.text, "")
            XCTAssertEqual(client.marked, "")
            XCTAssertFalse(doc.active)
            XCTAssertNil(doc.page)
            XCTAssertEqual(beeps, 1)
            XCTAssertEqual(notices.count, 1, "the 特別碼 is shown also without 特別碼提示")
            type("ak ", doc)
            XCTAssertEqual(client.text, "大")
        }
    }

    func test僅接受輸入特別碼RejectsAShortCodePick() throws {
        defaults.set(true, forKey: "arrayForceSP-array")
        let probe = document("array")
        var found: (String, Int)?
        for code in ["a", "s", "d", "f", "j", "k", "l", "e", "i", "o", "p", "q", "r", "u", "w", "y"] where found == nil {
            let words = model.array(code, mode: 1)
            for (index, word) in words.prefix(10).enumerated() where found == nil {
                let special = model.array(word, mode: 3)
                if special.count == 1, special[0] != code { found = (code, index) }
            }
        }
        let (code, index) = try XCTUnwrap(found)
        type(code, probe)
        type(String("1234567890"[String.Index(utf16Offset: index, in: "1234567890")]), probe)
        XCTAssertEqual(client.text, "")
        XCTAssertEqual(beeps, 1)
    }

    func test僅接受輸入特別碼RejectsANextWord() {
        defaults.set(true, forKey: "arrayForceSP-array")
        let doc = document("array")
        doc.suggest(["大"], revision: doc.revision)
        doc.handle(.shiftedDigit("1"), client: client)
        XCTAssertEqual(client.text, "")
        XCTAssertNil(doc.page)
        XCTAssertEqual(beeps, 1)
    }

    func test僅接受輸入特別碼StartsNoSentence() {
        defaults.set("smart", forKey: "selectionMode-array")
        let open = document("array")
        type("z ", open)
        XCTAssertEqual(client.text, "", "智慧選字 keeps the word")
        XCTAssertFalse(client.marked.isEmpty)
        defaults.set(true, forKey: "arrayForceSP-array")
        let only = document("array")
        type("z 2", only)
        XCTAssertEqual(client.text, "")
        XCTAssertEqual(client.marked, "")
        XCTAssertEqual(beeps, 1)
        type("ak ", only)
        XCTAssertEqual(client.text, "大", "the word is sent, and no sentence starts")
        XCTAssertEqual(client.marked, "")
    }

    func test行列40HasNo特別碼() {
        defaults.set(ArrayScope.array40.rawValue, forKey: "arrayExtensions")
        defaults.set(true, forKey: "arrayForceSP-array")
        let word = model.words("array40", ",,").first
        let doc = document("array")
        type(",, ", doc)
        XCTAssertEqual(client.text, word)
        XCTAssertEqual(notices, [])
    }

    func test反查輸入字根ShowsTheCodesOfTheChosenMethod() {
        type("onf 1", document("cj"))
        XCTAssertEqual(client.text, "你")
        XCTAssertEqual(notices, [], "(無) by default")
        // Another method's value changes nothing.
        defaults.set("phonetic", forKey: "reverseLookup-dayi")
        type("onf 1", document("cj"))
        XCTAssertEqual(notices, [])
        defaults.set("phonetic", forKey: "reverseLookup-cj")
        type("onf 1", document("cj"))
        XCTAssertEqual(client.text, "你")
        XCTAssertEqual(notices.count, 1)
        XCTAssertTrue(notices.first?.components(separatedBy: "|").contains("ㄋㄧˇ") == true, "\(notices)")
    }

    /// As DIME 2: the current method is not in the list, and a stored value of it counts as (無).
    func test反查LeavesOutTheCurrentMethod() {
        for method in InputMethod.allCases {
            let sources = Preferences.reverseLookupSources(for: method)
            XCTAssertEqual(sources, InputMethod.allCases.filter { $0 != method })
            defaults.set(method.rawValue, forKey: "reverseLookup-\(method.rawValue)")
            XCTAssertNil(Preferences.options(from: defaults, for: method).reverseLookup)
        }
        type("z 2", document("array"))
        XCTAssertEqual(client.text, "大")
        XCTAssertEqual(notices, [hint], "only the 特別碼")
    }

    func test反查ShowsTheNamesOfTheKeys() {
        defaults.set("cj", forKey: "reverseLookup-phonetic")
        let doc = document("phonetic")
        type("su3", doc)
        type("1", doc)
        XCTAssertEqual(client.text, "你")
        XCTAssertTrue(notices.first?.contains("人弓火") == true, "\(notices)")
    }

    func test反查Comes和特別碼() {
        defaults.set("cj", forKey: "reverseLookup-array")
        type("z 2", document("array"))
        XCTAssertEqual(notices.count, 1)
        let lines = notices.first?.components(separatedBy: "\n") ?? []
        XCTAssertEqual(lines.count, 2, "\(notices)")
        XCTAssertEqual(lines.first, "大")
        XCTAssertEqual(lines.last, hint)
    }

    func test智慧選字ShowsNo反查() {
        defaults.set("cj", forKey: "reverseLookup-phonetic")
        defaults.set("smart", forKey: "selectionMode-phonetic")
        let doc = document("phonetic")
        type("su3cl3", doc)
        XCTAssertTrue(doc.handle(.enter, client: client))
        XCTAssertEqual(client.text, "你好")
        XCTAssertEqual(notices, [])
    }

    func testAWildcardPickShowsItsCompleteCode() throws {
        let doc = document("cj")
        type("o?f ", doc)
        let page = try XCTUnwrap(doc.page)
        let index = try XCTUnwrap(page.words.prefix(9).firstIndex(of: "你"))
        type(String("1234567890"[String.Index(utf16Offset: index, in: "1234567890")]), doc)
        XCTAssertEqual(client.text, "你")
        XCTAssertEqual(notices, ["人弓火"])
        // 反查輸入字根 takes its place.
        defaults.set("phonetic", forKey: "reverseLookup-cj")
        let other = document("cj")
        type("o?f ", other)
        type(String("1234567890"[String.Index(utf16Offset: index, in: "1234567890")]), other)
        XCTAssertFalse(notices.first?.contains("人弓火") == true)
    }

    /// The candidates that follow a word must not replace its codes.
    func testANoticeStaysBesideTheCandidates() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main).visibleFrame
        let caret = NSRect(x: screen.midX, y: screen.midY, width: 1, height: 18)
        let text = "notice-" + UUID().uuidString
        func shown() -> Bool {
            NSApp.windows.contains { window in
                window.isVisible && window.contentView?.subviews.contains { ($0 as? NSTextField)?.stringValue == text } == true
            }
        }
        let palette = Palette()
        defer { palette.hide() }
        palette.present(nil, notice: text, at: caret) { _, _ in }
        XCTAssertTrue(shown())
        let doc = document("cj")
        doc.suggest(["天"], revision: doc.revision)
        palette.present(try XCTUnwrap(doc.page), notice: nil, at: caret) { _, _ in }
        XCTAssertTrue(shown())
    }
}
