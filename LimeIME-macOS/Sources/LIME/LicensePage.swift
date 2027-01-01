import AppKit

/// 版權說明, formatted, in a window of LIME (#449).
enum LicensePage {
    static var window: NSWindow?

    static func show(_ file: URL) {
        guard let markdown = try? String(contentsOf: file, encoding: .utf8) else {
            NSLog("LIME could not read %@", file.lastPathComponent)
            return
        }
        if window == nil {
            let scroll = NSTextView.scrollableTextView()
            scroll.frame = NSRect(x: 0, y: 0, width: 720, height: 640)
            let view = scroll.documentView as! NSTextView
            view.isEditable = false
            view.textContainerInset = NSSize(width: 16, height: 16)
            view.textStorage?.setAttributedString(text(markdown))
            let page = NSWindow(contentRect: scroll.frame, styleMask: [.titled, .closable, .resizable],
                                backing: .buffered, defer: false)
            page.title = "版權說明"
            page.contentView = scroll
            page.isReleasedWhenClosed = false
            page.center()
            window = page
        }
        SettingsWindow.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    /// The page as styled text, with the colors of the system so that it can be read in dark mode.
    static func text(_ markdown: String) -> NSAttributedString {
        guard let result = NSMutableAttributedString(html: Data(html(markdown).utf8), options: [
            .documentType: NSAttributedString.DocumentType.html,
            .characterEncoding: String.Encoding.utf8.rawValue
        ], documentAttributes: nil) else { return NSAttributedString(string: markdown) }
        result.addAttribute(.foregroundColor, value: NSColor.labelColor, range: NSRange(location: 0, length: result.length))
        return result
    }

    /// The Markdown that the license files use. Numbered lines keep their own numbers, and text with indented lines
    /// (the GPL) keeps its layout.
    static func html(_ markdown: String) -> String {
        var body = ""
        var block: [String] = []
        var fenced = false
        func flush() {
            defer { block = [] }
            guard let first = block.first else { return }
            if fenced {
                body += "<pre>" + escape(block.joined(separator: "\n")) + "</pre>"
            } else if first.hasPrefix("|") {
                body += "<table border=\"1\" cellspacing=\"0\" cellpadding=\"4\">"
                for (index, row) in block.enumerated() where !row.allSatisfy({ "|-: ".contains($0) }) {
                    let tag = index == 0 ? "th" : "td"
                    let cells = row.trimmingCharacters(in: CharacterSet(charactersIn: "| ")).components(separatedBy: "|")
                    body += "<tr>" + cells.map { "<\(tag)>\(inline($0.trimmingCharacters(in: .whitespaces)))</\(tag)>" }
                        .joined() + "</tr>"
                }
                body += "</table>"
            } else if isItem(first) {
                var items: [[String]] = []
                for line in block {
                    if isItem(line) { items.append([String(line.dropFirst(2))]) }
                    else { items[items.count - 1].append(line.trimmingCharacters(in: .whitespaces)) }
                }
                body += "<ul>" + items.map { "<li>\(inline(join($0)))</li>" }.joined() + "</ul>"
            } else if block.contains(where: { $0.hasPrefix(" ") || $0.hasPrefix("\t") }) {
                body += "<pre>" + inline(block.joined(separator: "\n")) + "</pre>"
            } else {
                body += "<p>" + inline(join(block)) + "</p>"
            }
        }
        for line in markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            if line.hasPrefix("```") {
                flush()
                fenced.toggle()
            } else if fenced {
                block.append(line)
            } else if line.trimmingCharacters(in: .whitespaces).isEmpty {
                flush()
            } else if let mark = line.range(of: "^#{1,6} ", options: .regularExpression) {
                flush()
                let level = line.distance(from: mark.lowerBound, to: mark.upperBound) - 1
                body += "<h\(level)>\(inline(String(line[mark.upperBound...])))</h\(level)>"
            } else if line.range(of: "^ {0,3}([-=_])\\1{2,} *$", options: .regularExpression) != nil {
                flush()
                body += "<hr>"
            } else {
                // A list or a table can follow a line of text, and a numbered line starts a paragraph.
                if let first = block.first, (line.hasPrefix("|") != first.hasPrefix("|"))
                    || (isItem(line) && !isItem(first))
                    || line.range(of: "^[0-9]+\\. ", options: .regularExpression) != nil { flush() }
                block.append(line)
            }
        }
        flush()
        return """
        <html><head><style>
        body { font-family: -apple-system; font-size: 13px; }
        pre { font-family: Menlo; font-size: 11px; white-space: pre-wrap; }
        </style></head><body>\(body)</body></html>
        """
    }

    private static func isItem(_ line: String) -> Bool { line.hasPrefix("- ") || line.hasPrefix("* ") }

    /// The lines of a paragraph. Chinese text gets no space where it was wrapped.
    private static func join(_ lines: [String]) -> String {
        lines.dropFirst().reduce(lines.first ?? "") { text, line in
            let chinese = (text.unicodeScalars.last?.value ?? 0) >= 0x2E80 && (line.unicodeScalars.first?.value ?? 0) >= 0x2E80
            return text + (chinese ? "" : " ") + line
        }
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func inline(_ text: String) -> String {
        var result = escape(text)
        for (pattern, replacement) in [
            ("\\[([^\\]]+)\\]\\((https?://[^)\\s]+)\\)", "<a href=\"$2\">$1</a>"),
            // A link to a file of the source code has no target here.
            ("\\[([^\\]]+)\\]\\([^)\\s]+\\)", "$1"),
            ("&lt;(https?://[^\\s]+?)&gt;", "<a href=\"$1\">$1</a>"),
            ("(?<![\">])(https?://[A-Za-z0-9._~:/?#@!$'*+,;=%-]*[A-Za-z0-9/#=_-])(?![^<]*</a>)", "<a href=\"$1\">$1</a>"),
            ("\\*\\*([^*]+)\\*\\*", "<b>$1</b>"),
            ("`([^`]+)`", "<code>$1</code>")
        ] {
            result = result.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        return result
    }
}
