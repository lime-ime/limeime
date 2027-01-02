import AppKit
import LimeMacCore

// Retain the fractional motion when the panel replaces its view after a page turn.
final class PageMotion {
    private var amount: CGFloat = 0
    private var last: TimeInterval = 0

    func step(x: CGFloat, y: CGFloat, precise: Bool, time: TimeInterval,
              phase: NSEvent.Phase = []) -> Int {
        let delta = abs(x) > abs(y) ? x : y
        if !precise || phase.contains(.began) || phase.contains(.cancelled) ||
            time - last > 0.25 || delta * amount < 0 { amount = 0 }
        last = time
        guard !phase.contains(.cancelled), delta != 0 else { return 0 }
        if precise {
            amount += delta
            guard abs(amount) >= 40 else { return 0 }
            amount.formTruncatingRemainder(dividingBy: 40)
        }
        return delta < 0 ? 1 : -1
    }
}

public final class CandidateView: NSView {
    fileprivate let page: Page
    let cells: [(Int, NSRect)]
    let style: CandidateStyle
    private let textFont: NSFont
    /// The row numbers and the page counter. DIME 2 draws them with the candidate font.
    let keyFont: NSFont
    /// How much taller a line is than at the default font, or how much lower. The rows follow it.
    private let extra: CGFloat
    /// The height of the controls.
    private let footer: CGFloat
    let disclosure: NSRect?
    let previous: NSRect?
    let next: NSRect?
    let counter: NSRect?
    let track: NSRect?
    private let textInset: CGFloat
    private let number: Int
    private let count: Int
    private var dragOffset: CGFloat?
    private var previewPage: Int? { didSet { needsDisplay = true } }
    var motion = PageMotion()
    public var choose: ((Int, UInt64) -> Void)?
    public var command: ((Key, UInt64) -> Void)?
    public override var isFlipped: Bool { true }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// The chosen font, or the system font if it is not installed any more.
    public static func font(for style: CandidateStyle) -> NSFont {
        NSFont(name: style.fontName, size: style.fontSize) ?? .systemFont(ofSize: style.fontSize)
    }

    public static func color(_ value: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(value >> 16 & 0xFF) / 255, green: CGFloat(value >> 8 & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    static func palette(_ style: CandidateStyle, _ appearance: NSAppearance) -> CandidatePalette {
        style.palette(dark: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
    }

    /// How much taller a line of `face` is than a line at the default size, or how much lower.
    static func extraHeight(_ face: NSFont) -> CGFloat {
        func line(_ face: NSFont) -> CGFloat { ceil(face.ascender - face.descender + face.leading) }
        return line(face) - line(.systemFont(ofSize: CandidateStyle.defaultSize))
    }

    /// The rounded box with its thin border, also that of a notice.
    static func drawBox(_ bounds: NSRect, radius: CGFloat, colors: CandidatePalette) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        color(colors[.itemBackground]).setFill()
        shape.fill()
        color(colors.border).setStroke()
        shape.stroke()
    }

    public init(page: Page, maxWidth: CGFloat, style: CandidateStyle = CandidateStyle()) {
        self.page = page
        self.style = style
        textFont = Self.font(for: style)
        keyFont = textFont
        extra = Self.extraHeight(textFont)
        footer = 24 + extra
        let grid = page.expanded
        let columns = max(1, min(page.columns, page.range.count))
        let rows = (page.range.count + columns - 1) / columns
        let pageSize = grid ? page.columns * 5 : page.keys.count
        let total = (page.words.count + pageSize - 1) / pageSize
        number = page.range.lowerBound / pageSize
        count = total
        let horizontal = page.horizontal
        let toggle = horizontal && page.words.count > page.keys.count
        let paging = horizontal && total > 1
        let font = textFont, small = keyFont
        func measure(_ string: String, _ face: NSFont) -> CGFloat {
            ceil((string as NSString).size(withAttributes: [.font: face]).width)
        }
        // The active shortcut row can change without a change of page.
        // Room for ␣ beside each key, so the columns stay when the highlight moves.
        let space = page.spaceTakes && page.keys.contains(" ") ? "␣" : ""
        let keyWidth = page.keys.prefix(page.shortcutCount).map {
            measure((page.suggestions ? "⇧" : "") + space + ($0 == " " ? "" : String($0)), small)
        }.max() ?? 0
        let inset: CGFloat = horizontal ? keyWidth + (grid ? 8 : 6) : keyWidth + 8
        textInset = inset
        let outer: CGFloat = horizontal ? (grid ? 3 : 2) : 4
        let rowHeight: CGFloat = (grid ? 28 : 24) + extra
        let height = 4 + CGFloat(rows) * rowHeight + (grid ? footer : 0)
        let rail: CGFloat = grid && paging ? 12 : 0
        let arrow: CGFloat = toggle ? min(26, max(0, maxWidth - 2 * outer)) : 0
        let button: CGFloat = 18
        let digits = measure("\(total)/\(total)", small) + 4
        let available = max(0, maxWidth - 2 * outer)
        let room = grid ? available : available - CGFloat(columns) * (inset + 18)
        let showButtons = paging && room >= arrow + 2 * button
        let showNumber = showButtons && room >= arrow + 2 * button + digits
        let controls = arrow + (showButtons ? 2 * button : 0) + (showNumber ? digits : 0)
        let budget = max(0, available - (grid ? rail : controls))
        let minimum: CGFloat = grid ? (columns == page.columns ? 56 : 38) : (page.horizontal ? 0 : 108)
        var widths = Array(repeating: minimum, count: columns)
        for (offset, index) in page.range.enumerated() {
            let column = offset % columns
            let text = measure(page.words[index], font)
            widths[column] = max(widths[column], text + inset + (horizontal ? 4 : 6))
        }
        // Cap the widest columns first. A single outlier must not compress its neighbours.
        var remaining = budget
        let narrowestFirst = widths.indices.sorted { widths[$0] < widths[$1] }
        for (offset, column) in narrowestFirst.enumerated() {
            let limit = floor(remaining / CGFloat(columns - offset))
            widths[column] = min(widths[column], limit)
            remaining -= widths[column]
        }
        let content = widths.reduce(0, +)
        let width = min(maxWidth, 2 * outer + (grid ? max(content + rail, controls) : content + controls))
        let controlY = grid ? height - footer : 2
        let end = width - outer - arrow
        disclosure = toggle ? NSRect(x: end, y: controlY, width: arrow, height: footer) : nil
        let start = grid ? outer : outer + content
        previous = showButtons ? NSRect(x: start, y: controlY, width: button, height: footer) : nil
        counter = showNumber ? NSRect(x: start + button, y: controlY, width: digits, height: footer) : nil
        next = showButtons ? NSRect(x: start + button + (showNumber ? digits : 0),
                                    y: controlY, width: button, height: footer) : nil
        track = rail > 0 ? NSRect(x: width - outer - rail, y: 3, width: rail, height: height - footer - 6) : nil
        cells = page.range.enumerated().map { offset, index in
            let column = offset % columns
            return (index, NSRect(x: outer + widths.prefix(column).reduce(0, +),
                                  y: 2 + CGFloat(offset / columns) * rowHeight,
                                  width: widths[column], height: rowHeight))
        }
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: height))
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(page.suggestions ? "聯想字詞" : "候選字")
        setAccessibilityValue(page.range.map { label($0) + " " + page.words[$0] }.joined(separator: "，"))
        if toggle { setAccessibilityHelp(grid ? "收合候選字" : "展開候選字") }
    }

    required init?(coder: NSCoder) { nil }

    private func label(_ index: Int) -> String {
        let offset = index - page.shortcutStart
        guard (0..<page.shortcutCount).contains(offset) else { return "" }
        // The keypad digit of the place, 0 for the tenth.
        if index >= page.keypadFrom { return String((offset + 1) % 10) }
        let key = page.keys[offset]
        // ␣ goes with the candidate that Space takes, not with the place. DIME 2 shows a blank for that key.
        let takes = page.spaceTakes && page.marked && index == page.selected && page.keys.contains(" ")
        return (page.suggestions ? "⇧" : "") + (takes ? "␣" : "") + (key == " " ? "" : String(key))
    }

    var thumb: NSRect? {
        guard let track else { return nil }
        let h = max(12, floor(track.height / CGFloat(count)))
        let y = track.minY + (track.height - h) * CGFloat(previewPage ?? number) / CGFloat(count - 1)
        return NSRect(x: track.minX, y: y, width: track.width, height: h)
    }

    func textRect(_ rect: NSRect) -> NSRect {
        NSRect(x: rect.minX + textInset, y: rect.midY - 9 - extra / 2,
               width: max(0, rect.width - textInset - 3), height: 20 + extra)
    }

    public override func draw(_ dirtyRect: NSRect) {
        let radius: CGFloat = page.expanded ? 12 : 11
        let colors = Self.palette(style, effectiveAppearance)
        let background = colors[.itemBackground], selection = colors[.selectedBackground]
        func text(_ value: Int, on base: Int) -> NSColor { Self.color(CandidatePalette.readable(value, on: base)) }
        let border = Self.color(colors.border)
        Self.drawBox(bounds, radius: radius, colors: colors)
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        if page.expanded {
            border.withAlphaComponent(0.23).setFill()
            for (_, rect) in cells where rect.minX == 3 && rect.minY > 2 {
                NSRect(x: 5, y: rect.minY, width: (track?.minX ?? bounds.width) - 10, height: 0.5).fill()
            }
            NSRect(x: 5, y: bounds.height - footer, width: bounds.width - 10, height: 0.5).fill()
        }
        for (index, rect) in cells {
            let highlighted = index == page.selected && page.marked && page.enabled(index)
            if highlighted {
                Self.color(selection).setFill()
                NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10).fill()
            }
            let color = highlighted ? text(colors[.selected], on: selection) : text(colors[.number], on: background)
            let key = label(index) as NSString
            let keySize = key.size(withAttributes: [.font: keyFont])
            if keySize.width + 4 <= rect.width {
                key.draw(at: NSPoint(x: rect.minX + 3, y: rect.midY - ceil(keySize.height / 2)),
                         withAttributes: [.font: keyFont, .foregroundColor: color])
            }
            let item = text(colors[page.suggestions ? .phrase : .item], on: background)
            let textColor = highlighted ? color : (page.enabled(index) ? item : item.withAlphaComponent(0.35))
            (page.words[index] as NSString).draw(in: textRect(rect),
                                                withAttributes: [.font: textFont, .foregroundColor: textColor,
                                                                 .paragraphStyle: style])
        }
        if let counter {
            let value = "\((previewPage ?? number) + 1)/\(count)" as NSString
            let size = value.size(withAttributes: [.font: keyFont])
            value.draw(at: NSPoint(x: round(counter.midX - size.width / 2), y: counter.midY - ceil(size.height / 2)),
                       withAttributes: [.font: keyFont, .foregroundColor: text(colors[.number], on: background)])
        }
        if let previous, let next {
            chevron(in: previous, dx: -1, dy: 0, enabled: number > 0)
            chevron(in: next, dx: 1, dy: 0, enabled: number + 1 < count)
        }
        if let disclosure {
            if !page.expanded {
                border.setFill()
                NSRect(x: disclosure.minX, y: 4, width: 1, height: footer - 4).fill()
            }
            chevron(in: disclosure, dx: 0, dy: page.expanded ? -1 : 1, enabled: true)
        }
        if let thumb, let track {
            border.withAlphaComponent(0.5).setFill()
            NSBezierPath(roundedRect: track.insetBy(dx: 4, dy: 0), xRadius: 2, yRadius: 2).fill()
            text(colors[.number], on: background).setFill()
            NSBezierPath(roundedRect: thumb.insetBy(dx: 3, dy: 0), xRadius: 3, yRadius: 3).fill()
        }
    }

    private func chevron(in rect: NSRect, dx: CGFloat, dy: CGFloat, enabled: Bool) {
        let path = NSBezierPath()
        let x = rect.midX, y = rect.midY
        path.move(to: NSPoint(x: x - 5 * dy - 1.5 * dx, y: y - 2 * dy - 3 * dx))
        path.line(to: NSPoint(x: x + 1.5 * dx, y: y + 2.5 * dy))
        path.line(to: NSPoint(x: x + 5 * dy - 1.5 * dx, y: y - 2 * dy + 3 * dx))
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.lineWidth = dy == 0 ? 1.5 : 2
        let colors = Self.palette(style, effectiveAppearance)
        let item = Self.color(CandidatePalette.readable(colors[.item], on: colors[.itemBackground]))
        item.withAlphaComponent(enabled ? 1 : 0.35).setStroke()
        path.stroke()
    }

    func turn(_ direction: Int) {
        guard direction != 0, (0..<count).contains(number + direction) else { return }
        command?(direction < 0 ? .pageUp : .pageDown, page.revision)
    }

    public override func scrollWheel(with event: NSEvent) {
        guard count > 1 else { return }
        turn(motion.step(x: event.scrollingDeltaX, y: event.scrollingDeltaY,
                         precise: event.hasPreciseScrollingDeltas, time: event.timestamp, phase: event.phase))
    }

    public override func mouseDown(with event: NSEvent) {
        press(convert(event.locationInWindow, from: nil))
    }

    func press(_ point: NSPoint) {
        if disclosure?.contains(point) == true { command?(.toggleCandidates, page.revision) }
        else if previous?.contains(point) == true { turn(-1) }
        else if next?.contains(point) == true { turn(1) }
        else if let track, let thumb, track.contains(point) {
            if thumb.contains(point) { dragOffset = point.y - thumb.minY }
            else { turn(point.y < thumb.minY ? -1 : 1) }
        } else if let (index, _) = cells.first(where: { $0.1.contains(point) }), page.enabled(index) {
            choose?(index, page.revision)
        }
    }

    public override func mouseDragged(with event: NSEvent) {
        drag(to: convert(event.locationInWindow, from: nil).y)
    }

    func drag(to y: CGFloat) {
        guard let dragOffset, let track, let thumb else { return }
        let fraction = (y - dragOffset - track.minY) / (track.height - thumb.height)
        previewPage = Int((min(1, max(0, fraction)) * CGFloat(count - 1)).rounded())
    }

    public override func mouseUp(with event: NSEvent) {
        finishDrag()
    }

    func finishDrag() {
        let destination = previewPage
        dragOffset = nil
        previewPage = nil
        if let destination, destination != number { command?(.candidatePage(destination), page.revision) }
    }
}

public final class Palette {
    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: true)
    /// A notice has its own window, so that the candidates that follow a word do not replace its codes.
    private let messages = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                   backing: .buffered, defer: true)
    private var dismissal: DispatchWorkItem?
    /// While the 中英 notice is visible: a click outside closes it, as in DIME 2 (NotifyWindow.cpp, _OnLButtonDown).
    private var clickMonitors: [Any] = []
    /// The visible notice has no time limit: the codes of 反查輸入字根 and 特別碼.
    private var holdsCodes = false
    /// Read at each presentation, so that a changed setting applies to the next window.
    private let style: () -> CandidateStyle
    /// A click on the 中英 notice changes the mode, as in DIME 2.
    private final class NoticeView: NSView {
        var click: (() -> Void)?
        private let style: CandidateStyle
        private let label: NSTextField

        /// The box of the candidate strip: its height, font, padding, corners, border and colours.
        init(_ text: String, style: CandidateStyle) {
            self.style = style
            label = NSTextField(labelWithString: text)
            label.font = CandidateView.font(for: style)
            label.sizeToFit()
            // A row of the strip and its 2 points above and below. A notice of more lines is as high as its text.
            let height = max(28 + CandidateView.extraHeight(CandidateView.font(for: style)), label.frame.height + 8)
            // 5 points to the text, as before the first key of the strip. The field has 2 of them inside.
            label.setFrameOrigin(NSPoint(x: 3, y: floor((height - label.frame.height) / 2)))
            super.init(frame: NSRect(x: 0, y: 0, width: label.frame.width + 6, height: height))
            addSubview(label)
            colorText()
        }

        required init?(coder: NSCoder) { nil }

        private func colorText() {
            let colors = CandidateView.palette(style, effectiveAppearance)
            label.textColor = CandidateView.color(
                CandidatePalette.readable(colors[.item], on: colors[.itemBackground]))
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            colorText()
            needsDisplay = true
        }

        override func draw(_ dirtyRect: NSRect) {
            CandidateView.drawBox(bounds, radius: 11, colors: CandidateView.palette(style, effectiveAppearance))
        }
        override func mouseDown(with event: NSEvent) { click?() }
        // DIME 2 closes its 中英 window at a right click on it too.
        override func rightMouseDown(with event: NSEvent) { if click != nil { window?.orderOut(nil) } }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? {
            click != nil && frame.contains(point) ? self : super.hitTest(point)
        }
    }

    public init(style: @escaping () -> CandidateStyle = { CandidateStyle() }) {
        self.style = style
        for panel in [panel, messages] {
            panel.isFloatingPanel = true
            panel.hidesOnDeactivate = false
            panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.floatingWindow)) + 1)
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
            panel.hasShadow = true
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.isReleasedWhenClosed = false
        }
    }

    /// The window of a notice, in the style of the candidate window.
    public static func noticeView(_ text: String, style: CandidateStyle) -> NSView {
        NoticeView(text, style: style)
    }

    /// The windows do not stay behind their owner.
    deinit { hide() }

    public func hide() {
        hideCandidates()
        dismissNotice()
    }

    public func hideCandidates() {
        panel.orderOut(nil)
        panel.contentView = nil
    }

    public func dismissNotice() {
        dismissal?.cancel()
        dismissal = nil
        holdsCodes = false
        clickMonitors.forEach(NSEvent.removeMonitor)
        clickMonitors = []
        messages.orderOut(nil)
        messages.contentView = nil
    }

    /// The 中文 or 英數 notice. It leaves the candidates as they are. As DIME 2, it does not come while codes are shown
    /// (UIPresenter.cpp:1815, _AnyHintSlotVisible).
    public func notify(_ text: String, seconds: Double, at caret: NSRect, click: @escaping () -> Void) {
        guard !holdsCodes else { return }
        show(text, seconds: seconds, at: caret, click: click)
    }

    /// `stays`: the notice has no time limit. The caller then dismisses it.
    public func present(_ page: Page?, notice: String?, stays: Bool = false, seconds: Double = 1.2, at caret: NSRect,
                        command: ((Key, UInt64) -> Void)? = nil,
                        choose: @escaping (Int, UInt64) -> Void) {
        guard page != nil || notice != nil, let frame = visibleFrame(caret) else { return }
        if let page {
            let candidates = CandidateView(page: page, maxWidth: frame.width, style: style())
            if let previous = panel.contentView as? CandidateView,
               previous.page.expanded == page.expanded, previous.page.keys == page.keys,
               previous.page.words == page.words {
                candidates.motion = previous.motion
            }
            candidates.choose = choose
            candidates.command = command
            panel.setFrame(NSRect(origin: origin(candidates.frame.size, at: caret, in: frame), size: candidates.frame.size),
                           display: false)
            panel.contentView = candidates
            panel.orderFrontRegardless()
        } else {
            hideCandidates()
        }
        if let notice { show(notice, seconds: stays ? nil : seconds, at: caret, click: nil) }
        else { place(caret, in: frame) }
    }

    private func visibleFrame(_ caret: NSRect) -> NSRect? {
        let screen = NSScreen.screens.first(where: { $0.frame.contains(caret.origin) }) ?? NSScreen.main
        return screen?.visibleFrame.insetBy(dx: 5, dy: 5)
    }

    private func origin(_ size: NSSize, at caret: NSRect, in frame: NSRect) -> NSPoint {
        let below = caret.minY - size.height - 4
        let x = max(frame.minX, min(caret.minX, frame.maxX - size.width))
        let y = below >= frame.minY ? below : max(frame.minY, min(caret.maxY + 4, frame.maxY - size.height))
        return NSPoint(x: x, y: y)
    }

    /// `seconds`: nil for a notice without a time limit.
    private func show(_ notice: String, seconds: Double?, at caret: NSRect, click: (() -> Void)?) {
        guard let frame = visibleFrame(caret) else { return }
        dismissNotice()
        guard let view = Self.noticeView(notice, style: style()) as? NoticeView else { return }
        view.click = click
        messages.setFrame(NSRect(origin: origin(view.frame.size, at: caret, in: frame), size: view.frame.size), display: false)
        messages.contentView = view
        messages.orderFrontRegardless()
        holdsCodes = seconds == nil
        if click != nil { closeAtClickOutside() }
        if let seconds {
            let task = DispatchWorkItem { [weak self] in self?.dismissNotice() }
            dismissal = task
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: task)
        }
        place(caret, in: frame)
    }

    /// A global monitor sees the clicks in other applications, and needs no permission for the mouse. A local one sees
    /// those in LIME's own windows.
    private func closeAtClickOutside() {
        let buttons: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        let other = NSEvent.addGlobalMonitorForEvents(matching: buttons) { [weak self] _ in self?.dismissNotice() }
        let own = NSEvent.addLocalMonitorForEvents(matching: buttons) { [weak self] event in
            if let self, event.window !== self.messages { self.dismissNotice() }
            return event
        }
        clickMonitors = [other, own].compactMap { $0 }
    }

    private func place(_ caret: NSRect, in frame: NSRect) {
        // The notice takes the other side of the caret line, or the free side of the candidates.
        if messages.isVisible, panel.isVisible {
            let size = messages.frame.size, list = panel.frame
            let above = max(caret.maxY, list.maxY) + 4
            let y = above + size.height <= frame.maxY ? above : min(caret.minY, list.minY) - size.height - 4
            messages.setFrameOrigin(NSPoint(x: messages.frame.minX, y: y))
        }
    }
}
