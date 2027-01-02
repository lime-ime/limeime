import AppKit
import XCTest
@testable import CandidateUI
@testable import LimeMacCore

/// The floating window of 中文 and 英數 looks like the candidate window.
final class NoticeStyleTests: XCTestCase {
    private func styles() -> [(String, CandidateStyle)] {
        var large = CandidateStyle()
        large.fontSize = 24
        var small = CandidateStyle()
        small.fontSize = 11
        var custom = CandidateStyle()
        custom.mode = .custom
        custom.custom[.itemBackground] = 0xFFF2CC
        custom.custom[.item] = 0x7F2200
        var named = CandidateStyle()
        named.fontName = "Menlo-Regular"
        var dark = CandidateStyle()
        dark.mode = .dark
        var light = CandidateStyle()
        light.mode = .light
        return [("default", CandidateStyle()), ("11pt", small), ("24pt", large), ("custom", custom),
                ("Menlo", named), ("always dark", dark), ("always light", light)]
    }

    private func strip(_ style: CandidateStyle) -> CandidateView {
        CandidateView(page: .sample(horizontal: true), maxWidth: 900, style: style)
    }

    private func bitmap(_ view: NSView, _ appearance: NSAppearance.Name) throws -> NSBitmapImageRep {
        view.appearance = NSAppearance(named: appearance)
        let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: image)
        return image
    }

    func testTheNoticeHasTheHeightFontBorderAndBackgroundOfTheCandidateStrip() throws {
        _ = NSApplication.shared
        for (name, style) in styles() {
            for text in ["中文", "英數"] {
                let list = strip(style)
                let notice = Palette.noticeView(text, style: style)
                XCTAssertEqual(notice.frame.height, list.frame.height, name)
                let label = try XCTUnwrap(notice.subviews.first as? NSTextField)
                XCTAssertEqual(label.font, CandidateView.font(for: style), name)
                XCTAssertEqual(notice.frame.width, label.frame.width + 6, name)
                for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                    let a = try bitmap(list, appearance), b = try bitmap(notice, appearance)
                    // The corner outside the shape, the border at the top, and the background below it.
                    for (y, corner) in [(0, true), (0, false), (3, false)] {
                        XCTAssertEqual(b.colorAt(x: corner ? 0 : b.pixelsWide / 2, y: y),
                                       a.colorAt(x: corner ? 0 : a.pixelsWide / 2, y: y),
                                       "\(name) \(appearance.rawValue) \(corner) \(y)")
                    }
                }
            }
        }
        try render()
    }

    /// The strip and the two notices, in light and in dark, for a person to look at.
    private func render() throws {
        guard let path = ProcessInfo.processInfo.environment["NOTICE_RENDER"] else { return }
        let width: CGFloat = 900, row: CGFloat = 64
        let all = styles()
        let size = NSSize(width: width, height: row * CGFloat(all.count) + 24)
        let sheet = NSImage(size: size)
        var images: [(NSImage, NSPoint)] = []
        for (half, appearance) in [NSAppearance.Name.aqua, .darkAqua].enumerated() {
            for (index, entry) in all.enumerated() {
                var x = CGFloat(half) * width / 2 + 16
                let y = size.height - 24 - row * CGFloat(index + 1)
                for view in [strip(entry.1), Palette.noticeView("中文", style: entry.1),
                             Palette.noticeView("英數", style: entry.1)] {
                    let image = NSImage(size: view.bounds.size)
                    image.addRepresentation(try bitmap(view, appearance))
                    images.append((image, NSPoint(x: x, y: y + (row - 10 - view.frame.height) / 2)))
                    x += view.frame.width + 14
                }
            }
        }
        sheet.lockFocus()
        NSColor(white: 0.93, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: width / 2, height: size.height).fill()
        NSColor(white: 0.16, alpha: 1).setFill()
        NSRect(x: width / 2, y: 0, width: width / 2, height: size.height).fill()
        for (index, entry) in all.enumerated() {
            (entry.0 as NSString).draw(at: NSPoint(x: 16, y: size.height - 24 - row * CGFloat(index) - 12),
                withAttributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.gray])
        }
        for (image, point) in images { image.draw(at: point, from: .zero, operation: .sourceOver, fraction: 1) }
        sheet.unlockFocus()
        let data = try XCTUnwrap(sheet.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?
            .representation(using: .png, properties: [:]))
        try data.write(to: URL(fileURLWithPath: path))
    }
}
