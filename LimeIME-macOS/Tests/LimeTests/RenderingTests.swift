import AppKit
import XCTest
import CandidateUI
@testable import LimeMacCore

final class RenderingTests: Fixture {
    func testOffscreenCandidates() throws {
        let client = FakeClient()
        var options = Options()
        options.selection = .smart
        let doc = Document(model: model, next: nil, options: options)
        for key in "fu4vu;4rm6m41l4" { doc.handle(.character(key), client: client) }
        doc.handle(.home, client: client)
        doc.handle(.down, client: client)
        for presentation in ["compact", "expanded"] {
            if presentation == "expanded" { doc.handle(.down, client: client) }
            for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                for scale in [1, 2] {
                    try render(doc, name: "\(presentation)-\(name)", appearance: appearance, scale: scale)
                }
            }
        }
    }

    private func render(_ doc: Document, name: String, appearance: NSAppearance.Name, scale: Int) throws {
            let page = try XCTUnwrap(doc.page)
            let view = CandidateView(page: page, maxWidth: 900)
            let look = try XCTUnwrap(NSAppearance(named: appearance))
            view.appearance = look
            let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,
                pixelsWide: Int(view.bounds.width) * scale, pixelsHigh: Int(view.bounds.height) * scale,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            bitmap.size = view.bounds.size
            let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context.cgContext, flipped: true)
            context.cgContext.translateBy(x: 0, y: view.bounds.height)
            context.cgContext.scaleBy(x: 1, y: -1)
            look.performAsCurrentDrawingAppearance { view.draw(view.bounds) }
            NSGraphicsContext.restoreGraphicsState()
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertGreaterThan(png.count, 1500)
            if let path = ProcessInfo.processInfo.environment["LIME_RENDER_DIR"] {
                try png.write(to: URL(fileURLWithPath: path).appendingPathComponent("candidates-\(name)-\(scale)x.png"))
            }
    }
}
