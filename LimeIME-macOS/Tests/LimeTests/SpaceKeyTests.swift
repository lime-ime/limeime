import XCTest
@testable import CandidateUI
@testable import LimeMacCore

/// Space in a candidate list, as in DIME 2: it takes the highlighted word.
final class SpaceKeyTests: Fixture {
    private let client = FakeClient()

    private func document(_ method: InputMethod, _ selection: SelectionMode) -> Document {
        var options = Options()
        options.method = method
        options.selection = selection
        return Document(model: model, next: nil, options: options) { _ in }
    }

    private func press(_ keys: [Key], _ doc: Document) {
        for key in keys { XCTAssertTrue(doc.handle(key, client: client), "\(key)") }
    }

    /// 大易 imo has 榕, 桐 and 櫺.
    private let imo: [Key] = [.character("i"), .character("m"), .character("o"), .space]

    func testDayiSpaceTakesTheWordThatTheUserMovedTo() {
        let doc = document(.dayi, .manual)
        press(imo + [.right, .space], doc)
        XCTAssertEqual(client.text, "桐")
    }

    func testDayiSpaceTakesThePreselectedWord() throws {
        XCTAssertTrue(Learning(pick: Learning.Pick(before: "梧", word: "桐")).write(to: model))
        client.precedingText = "梧"
        let doc = document(.dayi, .preselect)
        press(imo, doc)
        XCTAssertEqual(try XCTUnwrap(doc.page).selected, 1)
        press([.space], doc)
        XCTAssertEqual(client.text, "桐")
    }

    func testDayiSpaceKeepsTheCurrentChoiceOfTheCorrectionList() throws {
        let doc = document(.dayi, .smart)
        press(imo + [.down, .dayiAddress(.quote)], doc)
        XCTAssertEqual(client.marked, "桐")
        press([.down], doc)
        let page = try XCTUnwrap(doc.page)
        XCTAssertEqual(page.words[page.selected], "桐")
        press([.space], doc)
        XCTAssertNil(doc.page)
        XCTAssertEqual(client.marked, "桐")
        XCTAssertTrue(client.text.isEmpty)
    }

    /// 倉頡 huf has more words than one page. 以空白鍵換頁 is off for 倉頡 until the user turns it on.
    private let huf: [Key] = [.character("h"), .character("u"), .character("f"), .space, .down]

    func testSpaceTurnsThePageOfTheCorrectionListWhenTheOptionIsOn() throws {
        var options = Options()
        options.method = .cj
        options.selection = .smart
        options.spaceAsPageDown = true
        let doc = Document(model: model, next: nil, options: options) { _ in }
        press(huf, doc)
        let first = try XCTUnwrap(doc.page)
        XCTAssertGreaterThan(first.words.count, first.keys.count)
        press([.space], doc)
        XCTAssertEqual(doc.page?.selected, first.range.upperBound)
        XCTAssertTrue(client.text.isEmpty)
    }

    func testSpaceTakesTheHighlightedWordOfTheCorrectionListWhenTheOptionIsOff() throws {
        let doc = document(.cj, .smart)
        press(huf + [.right], doc)
        let page = try XCTUnwrap(doc.page)
        let word = page.words[page.selected]
        press([.space], doc)
        XCTAssertNil(doc.page)
        XCTAssertEqual(client.marked, word)
        XCTAssertTrue(client.text.isEmpty)
    }

    func testTheSpaceMarkIsOnTheWordThatSpaceTakes() throws {
        func labels(_ doc: Document) throws -> [String] {
            let view = CandidateView(page: try XCTUnwrap(doc.page), maxWidth: 900)
            return try XCTUnwrap(view.accessibilityValue() as? String).components(separatedBy: "，")
        }
        let doc = document(.dayi, .manual)
        press(imo, doc)
        XCTAssertEqual(try labels(doc).prefix(2), ["␣ 榕", "' 桐"])
        press([.right], doc)
        XCTAssertEqual(try labels(doc).prefix(2), [" 榕", "␣' 桐"])

        var options = Options()
        options.method = .dayi
        options.composeWhileTyping = true
        options.spaceAsPageDown = true
        let paging = Document(model: model, next: nil, options: options) { _ in }
        press([.character("i")], paging)
        let page = try XCTUnwrap(paging.page)
        XCTAssertGreaterThan(page.words.count, page.keys.count)
        XCTAssertFalse(try labels(paging).contains { $0.contains("␣") })
    }

    func testWhatDoesNotChange() throws {
        let dayi = document(.dayi, .manual)
        press(imo + [.space], dayi)
        XCTAssertEqual(client.text, "榕")
        let phonetic = document(.phonetic, .manual)
        press([.character("s"), .character("u"), .character("3"), .space], phonetic)
        let page = try XCTUnwrap(phonetic.page)
        XCTAssertEqual(page.selected, page.keys.count)
    }
}
