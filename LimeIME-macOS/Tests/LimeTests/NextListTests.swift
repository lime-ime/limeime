import XCTest
@testable import LimeMacCore
@testable import CandidateUI

/// The keys and controls of the next-word list, as in DIME 2.
final class NextListTests: Fixture {
    private let words = (0..<87).map { "詞\($0)" }
    private let client = FakeClient()

    private func list(horizontal: Bool = true) -> Document {
        var options = Options()
        options.horizontal = horizontal
        let doc = Document(model: model, next: nil, options: options) { _ in }
        doc.suggest(words, revision: doc.revision)
        return doc
    }

    private func command(_ key: Key, _ doc: Document) throws {
        doc.candidateCommand(key, revision: try XCTUnwrap(doc.page).revision, client: client)
    }

    func testButtonsAndWheelReachEveryEntry() throws {
        for horizontal in [true, false] {
            let doc = list(horizontal: horizontal)
            var seen = Set<String>()
            for _ in 0..<12 {
                let page = try XCTUnwrap(doc.page)
                XCTAssertFalse(page.marked)
                seen.formUnion(page.range.map { page.words[$0] })
                let view = CandidateView(page: page, maxWidth: 800)
                if horizontal {
                    XCTAssertNotNil(view.disclosure)
                    XCTAssertNotNil(view.next)
                }
                view.command = { key, token in doc.candidateCommand(key, revision: token, client: self.client) }
                view.turn(1)
            }
            XCTAssertEqual(seen.count, words.count, "horizontal \(horizontal)")
            XCTAssertEqual(doc.page?.range.upperBound, words.count)
        }
        XCTAssertTrue(client.text.isEmpty)
    }

    func testShiftDigitPicksFromTheShownPage() throws {
        let doc = list()
        try command(.pageDown, doc)
        XCTAssertTrue(doc.handle(.shiftedDigit("2"), client: client))
        XCTAssertEqual(client.text, "詞11")
    }

    func testClosedListLeavesCursorKeysToTheApplication() throws {
        for key in [Key.left, .right, .up, .down, .home, .end, .pageUp, .pageDown, .enter, .space] {
            let doc = list()
            XCTAssertFalse(doc.handle(key, client: client), "\(key)")
            XCTAssertNil(doc.page)
        }
        let doc = list()
        XCTAssertTrue(doc.handle(.escape, client: client))
        XCTAssertNil(doc.page)
        XCTAssertTrue(client.text.isEmpty)
    }

    func testExpandedListTakesCursorKeys() throws {
        let doc = list()
        try command(.toggleCandidates, doc)
        XCTAssertEqual(doc.page?.expanded, true)
        XCTAssertEqual(doc.page?.marked, false)
        XCTAssertTrue(doc.handle(.right, client: client))
        XCTAssertEqual(doc.page?.selected, 0)
        XCTAssertEqual(doc.page?.marked, true)
        XCTAssertTrue(doc.handle(.right, client: client))
        XCTAssertTrue(doc.handle(.down, client: client))
        XCTAssertEqual(doc.page?.selected, 7)
        XCTAssertTrue(doc.handle(.pageDown, client: client))
        XCTAssertEqual(doc.page?.selected, 37)
        XCTAssertTrue(doc.handle(.end, client: client))
        XCTAssertTrue(doc.handle(.escape, client: client))
        XCTAssertEqual(doc.page?.expanded, false)
        try command(.toggleCandidates, doc)
        XCTAssertTrue(doc.handle(.home, client: client))
        let selected = try XCTUnwrap(doc.page?.selected)
        XCTAssertTrue(doc.handle(.enter, client: client))
        XCTAssertEqual(client.text, words[selected])
        // Without a move, Return belongs to the application.
        let other = list()
        try command(.toggleCandidates, other)
        XCTAssertFalse(other.handle(.enter, client: client))
        XCTAssertNil(other.page)
    }

    /// KeyProcesser.cpp:568-579: a closed list takes no cursor key, in either layout.
    func testEveryKeyOfAClosedListReachesTheApplication() {
        for horizontal in [true, false] {
            for key in [Key.left, .right, .up, .down, .home, .end, .pageUp, .pageDown,
                        .enter, .space, .backspace, .delete, .pass] {
                let doc = list(horizontal: horizontal)
                XCTAssertFalse(doc.handle(key, client: client), "\(key) horizontal \(horizontal)")
                XCTAssertNil(doc.page)
                XCTAssertTrue(client.text.isEmpty)
            }
        }
    }

    /// KeyProcesser.cpp:581-640: an expanded list takes the cursor keys. Return and Space wait for a move,
    /// and the other keys go to the application.
    func testEveryKeyOfAnExpandedList() throws {
        for key in [Key.left, .right, .up, .down, .home, .end, .pageUp, .pageDown] {
            let doc = list()
            try command(.toggleCandidates, doc)
            XCTAssertTrue(doc.handle(key, client: client), "\(key)")
            XCTAssertEqual(doc.page?.expanded, true, "\(key)")
        }
        for key in [Key.enter, .space, .backspace, .delete, .pass] {
            let doc = list()
            try command(.toggleCandidates, doc)
            XCTAssertFalse(doc.handle(key, client: client), "\(key)")
            XCTAssertNil(doc.page)
        }
        XCTAssertTrue(client.text.isEmpty)
    }

    /// DIME 2 opens no phrase list in 智慧選字 (CandidateHandler.cpp:488 and _CommitSmart).
    func testSmartSelectionOffersNoNextWords() throws {
        var options = Options()
        options.selection = .smart
        let doc = Document(model: model, next: try NextWords(file: database), options: options) { _ in }
        for key in "su3cl3" { XCTAssertTrue(doc.handle(.character(key), client: client)) }
        XCTAssertTrue(doc.handle(.enter, client: client))
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertNil(doc.page)
    }
}
