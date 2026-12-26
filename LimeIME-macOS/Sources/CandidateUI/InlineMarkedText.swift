import AppKit

public enum InlineMarkedText {
    public static func render(_ text: String, activeUnit: NSRange?) -> NSAttributedString? {
        guard let activeUnit, activeUnit.location >= 0, activeUnit.length > 0,
              activeUnit.location <= text.utf16.count,
              activeUnit.length <= text.utf16.count - activeUnit.location else { return nil }
        let marked = NSMutableAttributedString(string: text, attributes: [
            .underlineStyle: NSUnderlineStyle.single.rawValue
        ])
        marked.addAttributes([
            .underlineStyle: NSUnderlineStyle.thick.rawValue,
            .underlineColor: NSColor.controlAccentColor,
            .backgroundColor: NSColor.controlAccentColor.withAlphaComponent(0.24)
        ], range: activeUnit)
        return marked
    }
}
