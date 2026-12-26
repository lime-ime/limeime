import XCTest
import CLime
@testable import LimeMacCore

final class FakeClient: TextClient {
    var isSecure = false
    var allowsContext = true
    var contextIsCurrent = true
    var accepts = true
    var text = ""
    var marked = ""
    var markCount = 0
    var selection = NSRange()
    var activeUnit: NSRange?
    var onInsert: (() -> Void)?

    func mark(_ text: String, selection: NSRange, activeUnit: NSRange?) {
        markCount += 1
        XCTAssertFalse(isSecure)
        XCTAssertLessThanOrEqual(NSMaxRange(selection), text.utf16.count)
        marked = text
        self.selection = selection
        self.activeUnit = activeUnit
    }

    func insert(_ string: String) -> Bool {
        XCTAssertFalse(isSecure)
        onInsert?()
        if accepts { text += string; marked = ""; activeUnit = nil }
        return accepts
    }
}

final class TypingTests: Fixture {
    let client = FakeClient()
    var saved = [Learning]()
    var beeps = 0

    func make(_ method: InputMethod = .phonetic, smart: Bool = false, simplified: Bool = false) -> Document {
        var options = Options()
        options.method = method
        options.selection = smart ? .smart : .manual
        options.simplified = simplified
        let doc = Document(model: model, next: nil, options: options) { [weak self] in self?.saved.append($0) }
        doc.beep = { [weak self] in self?.beeps += 1 }
        return doc
    }

    func type(_ keys: String, _ document: Document) {
        for key in keys {
            XCTAssertTrue(document.handle(key == " " ? .space : .character(key), client: client), "key \(key)")
        }
    }

    func testPhonetic() {
        let doc = make()
        type("su", doc)
        XCTAssertEqual(client.marked, "ㄋㄧ")
        type("31cl31", doc)
        XCTAssertEqual(client.text, "你好")
        XCTAssertTrue(client.marked.isEmpty)
        XCTAssertTrue(saved.isEmpty)
    }

    func testArraySymbolsAndDisabledSlot() throws {
        let doc = make(.array)
        type("w", doc)
        let page = try XCTUnwrap(doc.page)
        XCTAssertEqual(page.words[1], "⎔")
        doc.click(1, revision: page.revision, client: client)
        XCTAssertEqual(beeps, 1)
        type("11", doc)
        XCTAssertEqual(client.text, "，")
        type("hg11", doc)
        XCTAssertEqual(client.text, "，☐")
        type("a0", doc)
        XCTAssertEqual(client.text, "，☐要")
        type(",,2", doc)
        XCTAssertEqual(beeps, 2)
        XCTAssertEqual(client.text, "，☐要")
    }

    func testArrayRoutingAndUniqueHint() {
        let doc = make(.array)
        var hints: [String] = []
        doc.notice = { hints.append($0) }
        type(",,,'", doc)
        XCTAssertEqual(client.text, "米糕")
        XCTAssertTrue(saved.isEmpty)
        type("z 2", doc)
        XCTAssertEqual(client.text, "米糕大")
        XCTAssertEqual(hints.count, 1)
        XCTAssertEqual(model.array("ak", mode: LimeDeskArraySpecial), ["大"])
        XCTAssertEqual(model.array("大", mode: LimeDeskArraySpecialWord), ["ak"])
        XCTAssertTrue(model.array("大", mode: LimeDeskArrayWord).contains("z"))
        XCTAssertFalse(model.array(",,,;i").contains("𤒨"))
        for extensions in 1...3 {
            XCTAssertTrue(model.array(",,,;i", extensions: extensions).contains("𤒨"))
        }
    }

    func testCJAndUTF16() {
        let doc = make(.cj)
        type("onf 1vnd ", doc)
        XCTAssertEqual(client.text, "你好")
        type("aa 3", doc)
        XCTAssertEqual(client.text.utf16.count, 4)
        XCTAssertEqual(client.text, "你好𭥗")
        XCTAssertTrue(model.words("cj", "𭥗", reverse: true).contains("aa"))
    }

    func testBackspaceEscapeAndWrongCode() {
        let doc = make(.cj)
        type("aaaaa", doc)
        type("b", doc)
        XCTAssertEqual(beeps, 1)
        doc.handle(.backspace, client: client)
        XCTAssertEqual(doc.code, "aaaa")
        doc.handle(.escape, client: client)
        XCTAssertFalse(doc.active)
        type("zzzzz ", doc)
        XCTAssertFalse(doc.active)
        XCTAssertEqual(beeps, 2)
        XCTAssertEqual(client.text, "")
    }

    func testSymbolTableAndPaging() throws {
        let doc = make()
        type("`", doc)
        XCTAssertEqual(doc.page?.words.count, 1129)
        doc.handle(.space, client: client)
        XCTAssertEqual(doc.page?.start, 9)
        doc.handle(.down, client: client)
        XCTAssertEqual(doc.page?.range.count, 30)
        doc.handle(.escape, client: client)
        XCTAssertEqual(doc.page?.range.count, 9)
        doc.handle(.pageUp, client: client)
        let page = try XCTUnwrap(doc.page)
        XCTAssertEqual(page.start, 0)
        doc.click(3, revision: page.revision, client: client)
        XCTAssertEqual(client.text, "。")
        type("<1", doc)
        XCTAssertEqual(client.text, "。，")
    }

    func testTwoClientsRejectLateResultsAndClicks() throws {
        let first = make(), second = make(.cj), other = FakeClient()
        type("su3", first)
        let page = try XCTUnwrap(first.page)
        second.handle(.character("a"), client: other)
        first.finish(client)
        first.suggest(["late"], revision: page.revision)
        first.click(1, revision: page.revision, client: client)
        XCTAssertNil(first.page)
        XCTAssertEqual(client.text, "")
        XCTAssertEqual(client.marked, "")
        XCTAssertEqual(other.marked, "日")
    }

    func testTwentyPicksAndRestart() throws {
        for (method, keys, pick) in [(InputMethod.phonetic, "su3", "9"), (.cj, "zd ", "0"), (.array, "a", "0")] {
            var original: [String]?
            for i in 0...20 {
                if i == 20 { model = try Model(file: database) }
                let doc = make(method)
                type(keys, doc)
                let page = try XCTUnwrap(doc.page)
                if original == nil { original = page.words }
                XCTAssertEqual(original, page.words)
                if i < 20 {
                    let count = client.text.count
                    type(pick, doc)
                    XCTAssertGreaterThan(client.text.count, count)
                }
            }
        }
        XCTAssertTrue(saved.isEmpty)
    }

    func testSmartSentence() {
        let doc = make(smart: true)
        type("rup wu0 wu0 fu4cp3cl3", doc)
        XCTAssertEqual(client.marked, "今天天氣很好")
        XCTAssertEqual(client.text, "")
        doc.handle(.enter, client: client)
        XCTAssertEqual(client.text, "今天天氣很好")
        XCTAssertTrue(saved.isEmpty)
    }

    func testSmartKeepsCompositionThroughLiteralPicks() throws {
        let doc = make(smart: true)
        type("su3<1", doc)
        XCTAssertTrue(client.marked.hasSuffix("，"))
        XCTAssertTrue(client.text.isEmpty)
        let prefix = client.marked
        type("s?3", doc)
        let page = try XCTUnwrap(doc.page)
        let word = page.words[0]
        doc.handle(.enter, client: client)
        XCTAssertEqual(client.marked, prefix + word)
        XCTAssertTrue(client.text.isEmpty)
        doc.handle(.enter, client: client)
        XCTAssertEqual(client.text, prefix + word)
        XCTAssertTrue(saved.isEmpty)
    }

    func testSmartArrayShortCodeSymbolAndPhrase() throws {
        let doc = make(.array, smart: true)
        type("a0", doc)
        XCTAssertEqual(client.marked, "要")
        doc.handle(.down, client: client)
        let correction = try XCTUnwrap(doc.page)
        let shortCodes = model.array("a", mode: LimeDeskArrayPreview).filter { $0 != "⎔" }
        XCTAssertEqual(correction.words, shortCodes)
        doc.handle(.escape, client: client)
        type("w11,,,'", doc)
        XCTAssertEqual(client.marked, "要，米糕")
        XCTAssertTrue(client.text.isEmpty)
        doc.handle(.enter, client: client)
        XCTAssertEqual(client.text, "要，米糕")
    }

    func testSmartReleasesFirstPhraseAndKeepsTheRest() {
        let doc = make(.cj, smart: true)
        type(String(repeating: "a ", count: doc.options.smartRetention), doc)
        XCTAssertTrue(client.text.isEmpty)
        client.accepts = false
        type("a ", doc)
        XCTAssertEqual(client.marked.count, doc.options.smartRetention + 1)
        XCTAssertTrue(client.text.isEmpty)
        client.accepts = true
        type("a ", doc)
        XCTAssertEqual(client.text, "日日")
        XCTAssertEqual(client.marked, String(repeating: "日", count: doc.options.smartRetention))
        doc.handle(.enter, client: client)
        XCTAssertEqual(client.text, String(repeating: "日", count: doc.options.smartRetention + 2))
    }

    func testSmartMenuKeepsTableOrderAfterAcceptedCorrectionAndRestart() throws {
        let initial = model.words("phonetic", "su3")
        var order: [String] = []
        for i in 0...2 {
            model = try Model(file: database)
            let doc = make(smart: true)
            type("su3cl3", doc)
            doc.handle(.home, client: client)
            doc.handle(.down, client: client)
            let page = try XCTUnwrap(doc.page)
            XCTAssertEqual(page.words.filter { initial.contains($0) }, initial)
            if i == 0 { order = page.words }
            XCTAssertEqual(page.words.filter { order.contains($0) }, order)
            let index = try XCTUnwrap(page.words.firstIndex(of: "妳"))
            doc.click(index, revision: page.revision, client: client)
            doc.handle(.enter, client: client)
            let learning = try XCTUnwrap(saved.last)
            XCTAssertTrue(learning.write(to: model))
            XCTAssertGreaterThan(uses("@su3", "妳"), 0)
        }
        XCTAssertEqual(client.text, "妳好妳好妳好")
        XCTAssertEqual(saved.count, 3)
    }

    func testCorrectionOnlyAfterAcceptance() throws {
        for outcome in 0...4 {
            let doc = make(smart: true)
            type("su3cl3", doc)
            doc.handle(.home, client: client)
            doc.handle(.down, client: client)
            let page = try XCTUnwrap(doc.page)
            let index = try XCTUnwrap(page.words.firstIndex(of: "妳"))
            doc.click(index, revision: page.revision, client: client)
            XCTAssertEqual(client.marked, "妳好")
            client.accepts = outcome != 0
            client.isSecure = outcome == 1
            if outcome == 2 { client.onInsert = { doc.discard() } }
            if outcome == 3 { client.onInsert = { self.client.allowsContext = false } }
            doc.handle(.enter, client: client)
            XCTAssertEqual(saved.count, outcome == 4 ? 1 : 0)
            client.isSecure = false
            client.allowsContext = true
            client.onInsert = nil
        }
    }

    func testReadOnlyClientCanCorrectWithoutPersistingContext() throws {
        let before = uses("@su3", "妳")
        client.allowsContext = false
        var options = Options()
        options.selection = .smart
        let readOnly = try Model(file: database, readOnly: true)
        let doc = Document(model: readOnly, next: try NextWords(file: database), options: options) { [weak self] in
            self?.saved.append($0)
        }
        type("su3cl3", doc)
        doc.handle(.home, client: client)
        doc.handle(.down, client: client)
        let page = try XCTUnwrap(doc.page)
        let index = try XCTUnwrap(page.words.firstIndex(of: "妳"))
        doc.click(index, revision: page.revision, client: client)
        doc.handle(.enter, client: client)
        XCTAssertEqual(client.text, "妳好")
        doc.suggest(["late"], revision: doc.revision)
        XCTAssertNil(doc.page)
        XCTAssertTrue(saved.isEmpty)
        model = try Model(file: database)
        XCTAssertEqual(uses("@su3", "妳"), before)
    }

    func testSecureInputNeverReachesClient() {
        let doc = make(smart: true)
        client.isSecure = true
        for key in "su3cl3" { XCTAssertFalse(doc.handle(.character(key), client: client)) }
        XCTAssertFalse(doc.active)
        XCTAssertTrue(saved.isEmpty)
    }

    func testShiftSelectsNextWords() {
        let doc = make()
        doc.suggest(["好", "們"], revision: doc.revision)
        doc.handle(.shiftedDigit("2"), client: client)
        XCTAssertEqual(client.text, "們")
        doc.suggest(["們"], revision: doc.revision)
        type("c", doc)
        XCTAssertEqual(client.marked, "ㄏ")
    }

    func testMovedInsertionPointRejectsNextWordPick() {
        let doc = make()
        doc.suggest(["好", "們"], revision: doc.revision)
        client.contextIsCurrent = false
        XCTAssertFalse(doc.handle(.shiftedDigit("2"), client: client))
        XCTAssertTrue(client.text.isEmpty)
        XCTAssertNil(doc.page)
    }

    func testPreselectionHighlightsWithoutMovingTheTableRows() throws {
        var options = Options()
        options.selection = .preselect
        let doc = Document(model: model, next: nil, options: options) { [weak self] in self?.saved.append($0) }
        type("wu0 1fu4", doc)
        let page = try XCTUnwrap(doc.page)
        XCTAssertEqual(client.text, "天")
        XCTAssertEqual(page.words, model.words("phonetic", "fu4"))
        XCTAssertEqual(page.words[0], "企")
        XCTAssertEqual(page.words[page.selected], "氣")
        doc.handle(.enter, client: client)
        XCTAssertEqual(client.text, "天氣")
        XCTAssertTrue(saved.isEmpty)
    }

    func testPreselectionUsesNeitherMovedNorPrivateContext() throws {
        var options = Options()
        options.selection = .preselect
        let doc = Document(model: model, next: nil, options: options)
        type("wu0 1", doc)
        client.contextIsCurrent = false
        type("fu4", doc)
        XCTAssertEqual(doc.page?.selected, 0)
        client.allowsContext = false
        let privateModel = try Model(file: database, readOnly: true)
        let privateDoc = Document(model: privateModel, next: nil, options: options)
        type("wu0 1fu4", privateDoc)
        XCTAssertEqual(privateDoc.page?.selected, 0)
    }

    func testSimplifiedOutputAndVerticalArrayScope() throws {
        let simplifiedDocument = make(.array, simplified: true)
        type(",,,'", simplifiedDocument)
        XCTAssertEqual(client.text, "米糕")
        let phoneticDocument = make(simplified: true)
        type("wu0 1fu42", phoneticDocument)
        XCTAssertEqual(client.text, "米糕天气")
        var options = Options()
        options.method = .array
        options.horizontal = false
        options.arrayScope = .extAB
        let arrayDocument = Document(model: model, next: nil, options: options)
        type(",,,;i", arrayDocument)
        let page = try XCTUnwrap(arrayDocument.page)
        XCTAssertFalse(page.horizontal)
        XCTAssertTrue(page.words.contains("𤒨"))
    }

    func testArray40UsesItsTableAndSelectionKeys() throws {
        var options = Options()
        options.method = .array
        options.arrayScope = .array40
        let doc = Document(model: model, next: nil, options: options)
        type("aa ", doc)
        XCTAssertEqual(client.text, "二")
        type("h'", doc)
        let page = try XCTUnwrap(doc.page)
        XCTAssertEqual(page.keys, Array("'[]-=\"{}_"))
        XCTAssertEqual(page.words, model.words("array40", "h'"))
        type("'", doc)
        XCTAssertEqual(client.text, "二，")
        doc.suggest(["好", "們"], revision: doc.revision)
        doc.handle(.shiftedDigit("2"), client: client)
        XCTAssertEqual(client.text, "二，們")
    }

    func testShiftShortcutOnlyTogglesOnTheSelectedUnmodifiedTap() {
        var tap = ShiftTap()
        XCTAssertFalse(tap.changed(side: .left, shift: true, otherModifiers: false, shortcut: .rightShift))
        XCTAssertFalse(tap.changed(side: .left, shift: false, otherModifiers: false, shortcut: .rightShift))
        XCTAssertFalse(tap.changed(side: .right, shift: true, otherModifiers: false, shortcut: .rightShift))
        XCTAssertTrue(tap.changed(side: .right, shift: false, otherModifiers: false, shortcut: .rightShift))
        XCTAssertFalse(tap.changed(side: .left, shift: true, otherModifiers: false, shortcut: .eitherShift))
        tap.cancel()
        XCTAssertFalse(tap.changed(side: .left, shift: false, otherModifiers: false, shortcut: .eitherShift))
        XCTAssertFalse(tap.changed(side: .left, shift: true, otherModifiers: true, shortcut: .eitherShift))
        XCTAssertFalse(tap.changed(side: .left, shift: false, otherModifiers: false, shortcut: .eitherShift))
        XCTAssertFalse(tap.changed(side: .left, shift: true, otherModifiers: false, shortcut: .system))
        XCTAssertFalse(tap.changed(side: .left, shift: false, otherModifiers: false, shortcut: .system))
    }
}
