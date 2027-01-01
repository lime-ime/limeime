import AppKit
import SwiftUI
import XCTest
@testable import LIME
@testable import CandidateUI
@testable import LimeMacCore

final class AppearanceTests: XCTestCase {
    private let suite = "org.limeime.tests.appearance." + UUID().uuidString
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        _ = NSApplication.shared
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    private func style(_ method: InputMethod) -> CandidateStyle {
        Preferences.candidateStyle(from: defaults, for: method)
    }

    func testDefaults() {
        for method in InputMethod.allCases {
            let value = style(method)
            XCTAssertEqual(value.mode, .system)
            XCTAssertEqual(value.fontName, "")
            XCTAssertEqual(value.fontSize, 15)
            XCTAssertEqual(value.custom, .light)
        }
        XCTAssertEqual(CandidateColorMode.allCases.map(\.title), ["跟隨系統模式", "淡色模式", "深色模式", "自訂"])
        XCTAssertEqual(CandidateColor.allCases.map { CandidatePalette.light[$0] },
                       [0x000000, 0xFFFFFF, 0xFFFFFF, 0x008000, 0xB4B4B4, 0x63B4FB])
        XCTAssertEqual(CandidateColor.allCases.map { CandidatePalette.dark[$0] },
                       [0xDCDCDC, 0xFFFFFF, 0x1E1E1E, 0x90EE90, 0x808080, 0x0078D7])
    }

    func testTheModeChoosesTheColoursOfOneMethod() {
        defaults.set(CandidateColorMode.custom.rawValue, forKey: "colorMode-array")
        defaults.set(0xFF0000, forKey: "candidateColor2-array")
        XCTAssertEqual(style(.array).palette(dark: true)[.itemBackground], 0xFF0000)
        XCTAssertEqual(style(.cj).palette(dark: true), .dark)
        XCTAssertEqual(style(.cj).palette(dark: false), .light)
        defaults.set(CandidateColorMode.light.rawValue, forKey: "colorMode-cj")
        XCTAssertEqual(style(.cj).palette(dark: true), .light)
        defaults.set(CandidateColorMode.dark.rawValue, forKey: "colorMode-cj")
        XCTAssertEqual(style(.cj).palette(dark: false), .dark)
    }

    func testTheRulesOfDIME2ForColours() {
        XCTAssertEqual(CandidatePalette.readable(0xFFFFFF, on: 0xF0F0F0), 0x000000)
        XCTAssertEqual(CandidatePalette.readable(0x000000, on: 0xFFFFFF), 0x000000)
        XCTAssertEqual(CandidatePalette.light.border, 0xB2B2B2)
        XCTAssertEqual(CandidatePalette.dark.border, 0x616161)
    }

    func testAChosenFontBelongsToOneMethod() throws {
        let font = try XCTUnwrap(NSFont(name: "Menlo-Regular", size: 24))
        Preferences.setFont(font, for: .dayi, in: defaults)
        XCTAssertEqual(style(.dayi).fontName, "Menlo-Regular")
        XCTAssertEqual(style(.dayi).fontSize, 24)
        XCTAssertEqual(style(.array).fontName, "")
        Preferences.setFont(.systemFont(ofSize: 20), for: .dayi, in: defaults)
        XCTAssertEqual(style(.dayi).fontName, "")
        XCTAssertEqual(style(.dayi).fontSize, 20)
    }

    func testRestoreSetsOnlyTheAppearanceOfOneMethodBack() {
        defaults.set(false, forKey: "horizontalCandidates")
        for method in ["cj", "array"] {
            defaults.set(3, forKey: "colorMode-" + method)
            defaults.set(0x123456, forKey: "candidateColor0-" + method)
            defaults.set("Menlo-Regular", forKey: "fontName-" + method)
            defaults.set(30.0, forKey: "fontSize-" + method)
        }
        defaults.set("smart", forKey: "selectionMode-cj")
        Preferences.resetAppearance(of: .cj, in: defaults)
        XCTAssertEqual(style(.cj), CandidateStyle())
        XCTAssertTrue(Preferences.options(from: defaults, for: .cj).horizontal)
        XCTAssertEqual(Preferences.options(from: defaults, for: .cj).selection, .smart)
        XCTAssertEqual(style(.array).fontSize, 30)
    }

    func testALargerFontMakesALargerWindow() {
        var large = CandidateStyle()
        large.fontSize = 36
        for horizontal in [true, false] {
            let usual = CandidateView(page: .sample(horizontal: horizontal), maxWidth: 900)
            let view = CandidateView(page: .sample(horizontal: horizontal), maxWidth: 900, style: large)
            XCTAssertEqual(usual.bounds.height, horizontal ? 28 : 148)
            XCTAssertGreaterThan(view.bounds.height, usual.bounds.height)
            for (_, rect) in view.cells {
                XCTAssertGreaterThanOrEqual(view.textRect(rect).height, 36)
                XCTAssertTrue(rect.contains(view.textRect(rect)))
            }
        }
    }

    func testASmallerFontMakesLowerRows() {
        var small = CandidateStyle()
        small.fontSize = 10
        for horizontal in [true, false] {
            let view = CandidateView(page: .sample(horizontal: horizontal), maxWidth: 900, style: small)
            XCTAssertLessThan(view.bounds.height, horizontal ? 28 : 148)
            for (_, rect) in view.cells { XCTAssertTrue(rect.contains(view.textRect(rect))) }
        }
        let many = Page(words: Array(repeating: "國", count: 60), keys: Array("123456"), selected: 0,
                        expanded: false, horizontal: true, suggestions: false, revision: 0)
        let view = CandidateView(page: many, maxWidth: 900, style: small)
        for control in [view.disclosure, view.previous, view.counter, view.next] {
            XCTAssertLessThanOrEqual(control?.maxY ?? .infinity, view.bounds.maxY)
        }
    }

    func testRowNumbersUseTheChosenFont() {
        var look = CandidateStyle()
        look.fontName = "Menlo-Regular"
        look.fontSize = 24
        let view = CandidateView(page: .sample(horizontal: true), maxWidth: 900, style: look)
        XCTAssertEqual(view.keyFont.fontName, "Menlo-Regular")
        XCTAssertEqual(view.keyFont.pointSize, 24)
    }

    func testThePreviewShowsFewerCandidatesAndNoShortenedWord() {
        XCTAssertEqual(CandidatePreview.views(style: CandidateStyle(), horizontal: true).list.cells.count, 6)
        var large = CandidateStyle()
        large.fontSize = 32
        let views = CandidatePreview.views(style: large, horizontal: true)
        XCTAssertLessThan(views.list.cells.count, 6)
        XCTAssertLessThanOrEqual(views.list.bounds.width + 20 + views.notice.frame.width, 300)
        let glyph = ("國" as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 32)]).width
        for (_, rect) in views.list.cells {
            XCTAssertGreaterThanOrEqual(views.list.textRect(rect).width, glyph)
        }
        XCTAssertEqual(CandidatePreview.views(style: large, horizontal: false).list.cells.count, 6)
    }

    func testTheWindowIsDrawnWithTheChosenBackground() throws {
        var look = CandidateStyle()
        look.mode = .custom
        look.custom[.itemBackground] = 0xFF0000
        let view = CandidateView(page: .sample(horizontal: false), maxWidth: 900, style: look)
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        // Below the last row, inside the border.
        let pixel = try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh - 3)?
            .usingColorSpace(.sRGB))
        XCTAssertGreaterThan(pixel.redComponent, 0.9)
        XCTAssertLessThan(pixel.greenComponent, 0.2)
    }

    func testANoticeHasTheChosenFontAndColour() throws {
        var look = CandidateStyle()
        look.mode = .custom
        look.fontSize = 28
        look.custom[.item] = 0x0000FF
        let view = Palette.noticeView("中文", style: look)
        let label = try XCTUnwrap(view.subviews.first as? NSTextField)
        XCTAssertEqual(label.font?.pointSize, 28)
        XCTAssertEqual(label.textColor, CandidateView.color(0x0000FF))
    }

    func testTheSettingsWindowShowsThePreview() {
        let host = NSHostingController(rootView: Form { AppearanceRows(method: .cj, defaults: defaults) }
            .formStyle(.grouped).frame(width: 480, height: 540))
        let window = NSWindow(contentViewController: host)
        window.isReleasedWhenClosed = false
        func find(_ view: NSView) -> CandidateView? {
            view as? CandidateView ?? view.subviews.lazy.compactMap(find).first
        }
        func preview() -> CandidateView? {
            host.view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            return find(host.view)
        }
        XCTAssertEqual(preview()?.style, CandidateStyle())
        defaults.set(28.0, forKey: "fontSize-cj")
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: defaults)
        XCTAssertEqual(preview()?.style.fontSize, 28)
    }

    func testAChangeOfTheMethodClosesTheFontAndColourPanels() {
        defaults.set("phonetic", forKey: "method")
        let host = NSHostingController(rootView: SettingsForm().defaultAppStorage(defaults))
        let window = NSWindow(contentViewController: host)
        window.isReleasedWhenClosed = false
        window.orderFrontRegardless()
        FontChooser.shared.defaults = defaults
        defer {
            FontChooser.closePanels()
            FontChooser.shared.defaults = .standard
            window.orderOut(nil)
        }
        func wait() { RunLoop.main.run(until: Date().addingTimeInterval(0.3)) }
        wait()
        FontChooser.shared.show(for: .phonetic)
        NSColorPanel.shared.orderFront(nil)
        wait()
        XCTAssertTrue(NSFontPanel.shared.isVisible)
        XCTAssertTrue(NSColorPanel.shared.isVisible)
        defaults.set("cj", forKey: "method")
        wait()
        XCTAssertFalse(NSFontPanel.shared.isVisible)
        XCTAssertFalse(NSColorPanel.shared.isVisible)
    }
}
