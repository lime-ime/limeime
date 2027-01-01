import AppKit
import XCTest
@testable import CandidateUI
@testable import LimeMacCore

private let singles = "氣器企迄棄契汽泣砌憩訖乞磧喫葺繫跂緝妻揭欹礙絜亟猰气搽清愒忔".map { String($0) }
private let mixed = ["氣象局", "氣象", "氣相", "企", "氣", "器", "汽", "棄", "契"] + Array(singles.dropFirst(9))

private func sample(_ words: [String], grid: Bool = false, selected: Int = 0,
                    keys: String = "123456789", limit: CGFloat = 900) -> CandidateView {
    CandidateView(page: Page(words: words, keys: Array(keys), selected: selected, expanded: grid,
                             horizontal: true, suggestions: false, revision: 37), maxWidth: limit)
}

private extension NSRect {
    var middle: NSPoint { NSPoint(x: midX, y: midY) }
}

final class CandidatePanelTests: XCTestCase {
    func testNineSinglesAndPhrasesFitWithPagingAndDisclosure() throws {
        for source in [singles, mixed] {
            let words = (0..<304).map { source[$0 % source.count] }
            for grid in [false, true] {
                let view = sample(words, grid: grid)
                let arrow = try XCTUnwrap(view.disclosure)
                let pager = try XCTUnwrap(view.next)
                XCTAssertLessThanOrEqual(pager.maxX, arrow.minX)
                XCTAssertEqual(view.bounds.width - arrow.maxX, grid ? 3 : 2)
                XCTAssertLessThan(view.bounds.width, source == singles ? (grid ? 398 : 430) : (grid ? 458 : 490))
                XCTAssertEqual(view.cells.count, grid ? 30 : 9)
                for (index, rect) in view.cells {
                    let width = (words[index] as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 15)]).width
                    XCTAssertGreaterThanOrEqual(view.textRect(rect).width, width)
                    for control in [view.disclosure, view.previous, view.next, view.counter, view.track].compactMap({ $0 }) {
                        XCTAssertFalse(rect.intersects(control))
                    }
                }
                var keys: [Key] = []
                view.command = { key, token in XCTAssertEqual(token, 37); keys.append(key) }
                view.choose = { _, _ in XCTFail("A control must not commit") }
                view.press(try XCTUnwrap(view.previous).middle)
                view.press(pager.middle)
                view.press(arrow.middle)
                XCTAssertEqual(keys, [.pageDown, .toggleCandidates])
            }
        }
    }

    func testShortListsLastPageAndNarrowWindow() throws {
        let short = sample(["氣", "器"])
        XCTAssertNil(short.disclosure)
        XCTAssertNil(short.next)
        XCTAssertLessThan(short.bounds.width, 80)
        let one = sample(singles + ["乙"], grid: true, selected: 30)
        XCTAssertEqual(one.cells.count, 1)
        XCTAssertLessThan(one.bounds.width, 120)
        XCTAssertNotNil(one.disclosure)
        let narrow = sample([String(repeating: "氣", count: 40)] + singles, limit: 390)
        XCTAssertLessThanOrEqual(narrow.bounds.width, 390)
        XCTAssertNotNil(narrow.disclosure)
        XCTAssertTrue(narrow.cells.dropFirst().allSatisfy { narrow.textRect($0.1).width >= 15 })
        let dayi = sample(singles, keys: " '[]-\\\"{}_")
        var chosen: [Int] = []
        dayi.choose = { index, token in XCTAssertEqual(token, 37); chosen.append(index) }
        for (_, rect) in dayi.cells { dayi.press(rect.middle) }
        XCTAssertEqual(chosen, Array(0..<10))
    }

    func testWheelThresholdResetAndDirection() {
        let wheel = PageMotion()
        func step(_ x: CGFloat, _ y: CGFloat, _ time: TimeInterval, _ phase: NSEvent.Phase = []) -> Int {
            wheel.step(x: x, y: y, precise: true, time: time, phase: phase)
        }
        XCTAssertEqual(step(-14, 0, 1), 0)
        XCTAssertEqual(step(-14, 0, 1.1), 0)
        XCTAssertEqual(step(-14, 0, 1.2), 1)
        XCTAssertEqual(step(0, -38, 1.3), 1)
        XCTAssertEqual(step(20, 0, 1.4), 0)
        XCTAssertEqual(step(-30, 0, 1.5), 0)
        XCTAssertEqual(step(-20, 0, 2), 0)
        XCTAssertEqual(step(-25, 0, 2.1, .began), 0)
        XCTAssertEqual(step(-25, 0, 2.2, .cancelled), 0)
        XCTAssertEqual(step(99, -99, 2.3), 1)
        XCTAssertEqual(wheel.step(x: 0, y: 1, precise: false, time: 2.4), -1)
    }

    func testAppKitWheelEventsNeverSelectOrRunPastEdges() throws {
        func wheel(_ unit: CGScrollEventUnit, _ vertical: Int32, _ horizontal: Int32) throws -> NSEvent {
            let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: unit, wheelCount: 2,
                                              wheel1: vertical, wheel2: horizontal, wheel3: 0))
            return try XCTUnwrap(NSEvent(cgEvent: event))
        }
        for grid in [false, true] {
            let view = sample(singles + singles, grid: grid)
            var keys: [Key] = []
            view.command = { key, token in XCTAssertEqual(token, 37); keys.append(key) }
            view.choose = { _, _ in XCTFail("Wheel selected text") }
            view.scrollWheel(with: try wheel(.line, 1, 0))
            view.scrollWheel(with: try wheel(.pixel, 0, -14))
            view.scrollWheel(with: try wheel(.pixel, 0, -14))
            XCTAssertTrue(keys.isEmpty)
            view.scrollWheel(with: try wheel(.pixel, 0, -14))
            XCTAssertEqual(keys, [.pageDown])
            view.scrollWheel(with: try wheel(.line, -1, 0))
            XCTAssertEqual(keys, [.pageDown, .pageDown])
        }
        let short = sample(["地", "去"])
        short.command = { _, _ in XCTFail("Single page must stay put") }
        short.scrollWheel(with: try wheel(.line, -1, 0))
    }

    func testOffscreenMouseHitTargetsWithoutKeyWindow() throws {
        _ = NSApplication.shared
        let view = sample(singles)
        let window = NSPanel(contentRect: view.bounds, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.contentView = view
        var actions: [Key] = []
        view.command = { key, _ in actions.append(key) }
        for rect in [try XCTUnwrap(view.next), try XCTUnwrap(view.disclosure)] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown,
                location: view.convert(rect.middle, to: nil), modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            view.mouseDown(with: event)
        }
        XCTAssertEqual(actions, [.pageDown, .toggleCandidates])
        XCTAssertFalse(window.isVisible)
        XCTAssertFalse(window.isKeyWindow)
    }

    func testThumbAndBoundaries() throws {
        let words = (0..<95).map { String($0) }
        for (index, target) in [(0, 3), (90, 0)] {
            let view = sample(words, grid: true, selected: index)
            let handle = try XCTUnwrap(view.thumb)
            var keys: [Key] = []
            view.command = { key, token in XCTAssertEqual(token, 37); keys.append(key) }
            view.turn(index == 0 ? -1 : 1)
            view.press(handle.middle)
            view.drag(to: index == 0 ? 999 : -999)
            XCTAssertTrue(keys.isEmpty)
            view.finishDrag()
            XCTAssertEqual(keys, [.candidatePage(target)])
        }
    }
}

final class CandidateSelectionTests: Fixture {
    func testSmartSelectionSurvivesClickDragAndStaleCallbacks() throws {
        var options = Options()
        options.selection = .smart
        let client = FakeClient()
        let doc = Document(model: model, next: nil, options: options)
        for key in "fu4vu;4rm6m41l4" { doc.handle(.character(key), client: client) }
        for key in [Key.home, .down, .right, .right] { doc.handle(key, client: client) }
        let original = try XCTUnwrap(doc.page)
        let marked = client.marked
        func toggle() throws {
            let current = try XCTUnwrap(doc.page)
            let panel = CandidateView(page: current, maxWidth: 900)
            panel.command = { doc.candidateCommand($0, revision: $1, client: client) }
            panel.press(try XCTUnwrap(panel.disclosure).middle)
        }
        try toggle()
        XCTAssertEqual(doc.page?.expanded, true)
        doc.candidateCommand(.candidatePage(1), revision: original.revision, client: client)
        XCTAssertEqual(doc.page?.selected, original.selected)
        doc.candidateCommand(.candidatePage(1), revision: try XCTUnwrap(doc.page).revision, client: client)
        let selected = try XCTUnwrap(doc.page).selected
        XCTAssertEqual(selected, 30 + original.selected)
        try toggle()
        XCTAssertEqual(doc.page?.expanded, false)
        XCTAssertEqual(doc.page?.selected, selected)
        XCTAssertEqual(doc.page?.words, original.words)
        XCTAssertEqual(client.marked, marked)
    }
}
