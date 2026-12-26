import AppKit
import LimeMacCore

public final class CandidateView: NSView {
    private let page: Page
    private let cells: [(Int, NSRect)]
    private let textFont = NSFont.systemFont(ofSize: 15)
    private let keyFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium)
    private let disclosure: NSRect?
    public var choose: ((Int, UInt64) -> Void)?
    public var command: ((Key, UInt64) -> Void)?
    public override var isFlipped: Bool { true }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    public init(page: Page, maxWidth: CGFloat) {
        self.page = page
        let columns = page.expanded ? page.columns : min(page.columns, page.range.count)
        let rows = (page.range.count + columns - 1) / columns
        let hasDisclosure = page.horizontal && !page.suggestions && page.words.count > page.keys.count
        let accessory: CGFloat = hasDisclosure && !page.expanded ? 28 : 0
        let labelInset: CGFloat = page.suggestions ? 26 : 18
        let minWidth: CGFloat = page.horizontal ? 40 : 108
        var widths = Array(repeating: minWidth, count: columns)
        let font = textFont
        for (offset, index) in page.range.enumerated() {
            let column = offset % columns
            let width = (page.words[index] as NSString).size(withAttributes: [.font: font]).width
            widths[column] = max(widths[column], ceil(width) + labelInset + 6)
        }
        if page.expanded {
            let compactWidth = page.range.prefix(page.keys.count).reduce(CGFloat(28)) { result, index in
                let textWidth = (page.words[index] as NSString).size(withAttributes: [.font: font]).width
                return result + max(minWidth, ceil(textWidth) + labelInset + 6)
            }
            let minimum = ceil(compactWidth / CGFloat(columns))
            widths = widths.map { max($0, minimum) }
        }
        let available = max(0, maxWidth - accessory - 8)
        let shrink = min(1, available / widths.reduce(0, +))
        widths = widths.map { floor($0 * shrink) }
        let contentWidth = widths.reduce(0, +)
        let rowHeight: CGFloat = page.expanded ? 28 : 24
        let height = 4 + CGFloat(rows) * rowHeight + (page.expanded ? 24 : 0)
        let width = contentWidth + accessory + 8
        disclosure = hasDisclosure ? NSRect(x: width - 29, y: page.expanded ? height - 24 : 2,
                                             width: 25, height: 24) : nil
        cells = page.range.enumerated().map { offset, index in
            let column = offset % columns
            return (index, NSRect(x: 4 + widths.prefix(column).reduce(0, +),
                                  y: 2 + CGFloat(offset / columns) * rowHeight,
                                  width: widths[column], height: rowHeight))
        }
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: height))
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(page.suggestions ? "聯想字詞" : "候選字")
        setAccessibilityValue(page.range.map { label($0) + " " + page.words[$0] }.joined(separator: "，"))
    }

    required init?(coder: NSCoder) { nil }

    private func label(_ index: Int) -> String {
        let offset = index - page.shortcutStart
        guard (0..<page.shortcutCount).contains(offset) else { return "" }
        let key = page.keys[offset]
        return (page.suggestions ? "⇧" : "") + (key == " " ? "␣" : String(key))
    }

    public override func draw(_ dirtyRect: NSRect) {
        let radius: CGFloat = page.expanded ? 12 : 8
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        NSColor.windowBackgroundColor.setFill()
        shape.fill()
        NSColor.separatorColor.withAlphaComponent(0.32).setStroke()
        shape.stroke()
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let showDividers = page.expanded
        if showDividers {
            NSColor.separatorColor.withAlphaComponent(0.23).setFill()
            for (_, rect) in cells where rect.minX == 4 && rect.minY > 2 {
                NSRect(x: 5, y: rect.minY, width: bounds.width - 10, height: 0.5).fill()
            }
            NSRect(x: 5, y: bounds.height - 24, width: bounds.width - 10, height: 0.5).fill()
        }
        for (index, rect) in cells {
            let highlighted = index == page.selected && !page.suggestions && page.enabled(index)
            if highlighted {
                NSColor.controlAccentColor.setFill()
                NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 7, yRadius: 7).fill()
            }
            let color: NSColor = highlighted ? .white : .secondaryLabelColor
            (label(index) as NSString).draw(at: NSPoint(x: rect.minX + 4, y: rect.midY - 6),
                                          withAttributes: [.font: keyFont, .foregroundColor: color])
            let inset: CGFloat = page.suggestions ? 26 : 18
            let textColor: NSColor = highlighted ? .white : (page.enabled(index) ? .labelColor : .disabledControlTextColor)
            (page.words[index] as NSString).draw(in: NSRect(x: rect.minX + inset, y: rect.midY - 9,
                                                           width: max(0, rect.width - inset - 4), height: 20),
                                                withAttributes: [.font: textFont, .foregroundColor: textColor,
                                                                 .paragraphStyle: style])
        }
        if page.expanded {
            let size = page.columns * 5
            let pages = (page.words.count + size - 1) / size
            ("\(page.range.lowerBound / size + 1) / \(pages)" as NSString).draw(
                at: NSPoint(x: 10, y: bounds.height - 18),
                withAttributes: [.font: keyFont, .foregroundColor: NSColor.secondaryLabelColor])
        }
        if let disclosure {
            let chevron = NSBezierPath()
            let direction: CGFloat = page.expanded ? -1 : 1
            chevron.move(to: NSPoint(x: disclosure.midX - 4, y: disclosure.midY - 2 * direction))
            chevron.line(to: NSPoint(x: disclosure.midX, y: disclosure.midY + 2 * direction))
            chevron.line(to: NSPoint(x: disclosure.midX + 4, y: disclosure.midY - 2 * direction))
            NSColor.secondaryLabelColor.setStroke()
            chevron.lineWidth = 1.5
            chevron.stroke()
        }
    }

    public override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if disclosure?.contains(point) == true {
            command?(.toggleCandidates, page.revision)
            return
        }
        if let (index, _) = cells.first(where: { $0.1.contains(point) }), page.enabled(index) {
            choose?(index, page.revision)
        }
    }
}

public final class Palette {
    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: true)
    private var dismissal: DispatchWorkItem?

    public init() {
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.floatingWindow)) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.hasShadow = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.isReleasedWhenClosed = false
    }

    public func hide() {
        dismissal?.cancel()
        dismissal = nil
        panel.orderOut(nil)
        panel.contentView = nil
    }

    public func present(_ page: Page?, notice: String?, at caret: NSRect,
                        command: ((Key, UInt64) -> Void)? = nil,
                        choose: @escaping (Int, UInt64) -> Void) {
        dismissal?.cancel()
        dismissal = nil
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(caret.origin) }) ?? NSScreen.main
        else { return }
        let frame = screen.visibleFrame.insetBy(dx: 5, dy: 5)
        let view: NSView
        if let page {
            let candidates = CandidateView(page: page, maxWidth: frame.width)
            candidates.choose = choose
            candidates.command = command
            view = candidates
        } else if let notice {
            let label = NSTextField(labelWithString: notice)
            label.font = .systemFont(ofSize: 15, weight: .medium)
            label.sizeToFit()
            label.setFrameOrigin(NSPoint(x: 14, y: 9))
            view = NSView(frame: NSRect(x: 0, y: 0, width: label.frame.width + 28, height: label.frame.height + 18))
            view.wantsLayer = true
            view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            view.layer?.cornerRadius = 9
            view.addSubview(label)
            let task = DispatchWorkItem { [weak self] in self?.hide() }
            dismissal = task
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: task)
        } else { return }
        let size = view.frame.size
        let below = caret.minY - size.height - 4
        let x = max(frame.minX, min(caret.minX, frame.maxX - size.width))
        let y = below >= frame.minY ? below : max(frame.minY, min(caret.maxY + 4, frame.maxY - size.height))
        panel.setFrame(NSRect(origin: NSPoint(x: x, y: y), size: size), display: false)
        panel.contentView = view
        panel.orderFrontRegardless()
    }
}
