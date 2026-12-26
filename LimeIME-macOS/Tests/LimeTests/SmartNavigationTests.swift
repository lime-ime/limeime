import AppKit
import CandidateUI
import XCTest
@testable import LimeMacCore

final class SmartNavigationTests: Fixture {
    func testPhoneticPhraseTrace() throws {
        var options = Options()
        options.selection = .smart
        let client = FakeClient()
        var saved: [Learning] = []
        let doc = Document(model: model, next: nil, options: options) { saved.append($0) }
        for key in "fu4vu;4rm6m41l4" { XCTAssertTrue(doc.handle(.character(key), client: client)) }
        print("Smart mark without preceding text:", client.marked)
        doc.handle(.home, client: client)
        doc.handle(.down, client: client)
        let page = try XCTUnwrap(doc.page)
        print("Correction first page:", page.words.prefix(9), "selected:", page.selected)
        print("Phrase-menu locations:", page.words.enumerated().filter { ["氣象", "氣象局", "氣相"].contains($0.element) })
        print("Exact rows:", ["fu4", "vu;4", "rm6", "m4", "1l4"].map { Array(model.words("phonetic", $0).prefix(5)) })
        XCTAssertTrue(client.text.isEmpty)
        XCTAssertEqual(client.marked, "氣象局預報")
        doc.handle(.right, client: client)
        doc.handle(.right, client: client)
        XCTAssertEqual(doc.page?.words[doc.page!.selected], "氣相")
        doc.handle(.enter, client: client)
        XCTAssertEqual(client.marked, "氣相局預報")
        XCTAssertEqual(client.activeUnit, NSRange(location: 1, length: 1))
        XCTAssertTrue(saved.isEmpty)
        doc.handle(.enter, client: client)
        XCTAssertEqual(client.text, "氣相局預報")
        XCTAssertNil(client.activeUnit)
        XCTAssertEqual(saved.count, 1)
        XCTAssertTrue(saved.flatMap(\.records).contains { $0.word == "氣相" })
    }

    func testLeftTargetsYuAndCorrectionHighlightDoesNotMoveThatTarget() throws {
        var options = Options()
        options.selection = .smart
        let client = FakeClient()
        let doc = Document(model: model, next: nil, options: options)
        for key in "fu4vu;4rm6m41l4" { doc.handle(.character(key), client: client) }
        XCTAssertEqual(client.activeUnit, NSRange(location: 4, length: 1))
        doc.handle(.left, client: client)
        let target = try XCTUnwrap(client.activeUnit)
        XCTAssertEqual(target, NSRange(location: 3, length: 1))
        XCTAssertEqual((client.marked as NSString).substring(with: target), "預")
        XCTAssertEqual(client.selection, NSRange(location: 4, length: 0))
        doc.handle(.down, client: client)
        doc.handle(.right, client: client)
        doc.handle(.right, client: client)
        let page = try XCTUnwrap(doc.page)
        print("Left, Down, Right, Right:", page.selected, page.words[page.selected], target)
        XCTAssertEqual(client.activeUnit, target)
        XCTAssertEqual(doc.correctionAnchor, target.location)
        let correction = try XCTUnwrap(page.words.firstIndex(of: "遇"))
        doc.handle(.home, client: client)
        for _ in 0..<correction { doc.handle(.right, client: client) }
        doc.handle(.enter, client: client)
        XCTAssertEqual((client.marked as NSString).substring(with: target), "遇")
        doc.handle(.escape, client: client)
        XCTAssertTrue(client.marked.isEmpty)
        XCTAssertNil(client.activeUnit)
    }

    func testActiveUnitAndAttributedRangeCountUTF16() throws {
        let smart = try XCTUnwrap(SmartBuffer(model: model, phonetic: false, before: ""))
        XCTAssertNil(smart.activeRange)
        XCTAssertTrue(smart.insert(key: "", words: ["𠮷"], kind: .literal, picked: 0))
        XCTAssertTrue(smart.insert(key: "", words: ["好"], kind: .literal, picked: 0))
        XCTAssertEqual(smart.activeRange, NSRange(location: 2, length: 1))
        smart.move(2)
        smart.move(2)
        let range = try XCTUnwrap(smart.activeRange)
        XCTAssertEqual(range, NSRange(location: 0, length: 2))
        let rendered = try XCTUnwrap(InlineMarkedText.render(smart.text, activeUnit: range))
        var effective = NSRange()
        XCTAssertNotNil(rendered.attribute(.backgroundColor, at: 1, effectiveRange: &effective))
        XCTAssertEqual(effective, range)
        XCTAssertNil(rendered.attribute(.backgroundColor, at: 2, effectiveRange: nil))
        XCTAssertNil(InlineMarkedText.render(smart.text, activeUnit: NSRange(location: 2, length: 2)))
        smart.move(3)
        smart.move(3)
        XCTAssertEqual(smart.activeRange, NSRange(location: 2, length: 1))
    }

    func testCorrectionArrowsDoNotRewriteCompositionAndClosedArrowsMoveCaret() throws {
        var options = Options()
        options.selection = .smart
        options.horizontal = false
        let client = FakeClient()
        let doc = Document(model: model, next: nil, options: options)
        for key in "fu4vu;4rm6m41l4" { doc.handle(.character(key), client: client) }
        let end = client.selection
        doc.handle(.left, client: client)
        XCTAssertLessThan(client.selection.location, end.location)
        doc.handle(.home, client: client)
        doc.handle(.down, client: client)
        let initial = try XCTUnwrap(doc.page)
        let markCount = client.markCount
        let caret = client.selection
        doc.handle(.left, client: client)
        XCTAssertEqual(doc.page?.selected, 0)
        doc.handle(.right, client: client)
        XCTAssertEqual(doc.page?.selected, 1)
        XCTAssertEqual(doc.page?.words, initial.words)
        XCTAssertEqual(client.selection, caret)
        XCTAssertEqual(client.markCount, markCount)
        doc.handle(.escape, client: client)
        XCTAssertNil(doc.page)
        XCTAssertEqual(client.marked, "氣象局預報")
        doc.handle(.right, client: client)
        XCTAssertGreaterThan(client.selection.location, caret.location)
    }

    func testDisclosureAndPageEdgesKeepSelectionAndRowShortcuts() throws {
        var options = Options()
        options.selection = .smart
        let client = FakeClient()
        let doc = Document(model: model, next: nil, options: options)
        for key in "fu4vu;4rm6m41l4" { doc.handle(.character(key), client: client) }
        doc.handle(.home, client: client)
        doc.handle(.down, client: client)
        let compact = try XCTUnwrap(doc.page)
        doc.candidateCommand(.toggleCandidates, revision: compact.revision, client: client)
        XCTAssertEqual(doc.page?.columns, 6)
        XCTAssertEqual(doc.page?.range, 0..<30)
        doc.handle(.end, client: client)
        XCTAssertEqual(doc.page?.selected, 29)
        doc.handle(.right, client: client)
        let next = try XCTUnwrap(doc.page)
        XCTAssertEqual(next.selected, 30)
        XCTAssertEqual(next.shortcutStart, 30)
        XCTAssertEqual(next.range.lowerBound, 30)
        XCTAssertEqual(next.words, compact.words)
        doc.handle(.left, client: client)
        XCTAssertEqual(doc.page?.selected, 29)
        doc.handle(.escape, client: client)
        XCTAssertEqual(doc.page?.expanded, false)
        XCTAssertEqual(doc.page?.selected, 29)
        doc.handle(.escape, client: client)
        XCTAssertNil(doc.page)
        XCTAssertEqual(client.marked, "氣象局預報")
    }
}
