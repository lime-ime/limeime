import AppKit
import InputMethodKit
@testable import LIME
@testable import LimeMacCore

/// An application as InputMethodKit presents it, for the real Client of LIME.
final class TestHost: NSObject, IMKTextInput {
    private let noMark = NSRange(location: NSNotFound, length: NSNotFound)
    var secure = false
    /// False: the application reports no positions and no text.
    var reports = true
    var text = ""
    var marked = ""
    var markedSelection = NSRange()
    var attempts: [String] = []
    var afterInsert: (() -> Void)?
    var bundle = "com.apple.TextEdit"

    func makeClient() -> Client {
        let client = Client(self)
        client.secureInput = { [weak self] in self?.secure ?? true }
        return client
    }

    /// The place of the caret, after a replacement range moved it from the end.
    private var insertion: Int?
    private var place: Int { min(insertion ?? text.utf16.count, text.utf16.count) }
    /// The text with the marked text at its place.
    var shown: String {
        let all = text as NSString
        return all.substring(to: place) + marked + all.substring(from: place)
    }

    func bundleIdentifier() -> String! { bundle }
    func markedRange() -> NSRange {
        !reports || marked.isEmpty ? noMark : NSRange(location: place, length: marked.utf16.count)
    }
    func selectedRange() -> NSRange {
        guard reports else { return noMark }
        return NSRange(location: place + (marked.isEmpty ? 0 : markedSelection.location), length: 0)
    }
    func length() -> Int { reports ? (text + marked).utf16.count : NSNotFound }
    func attributedSubstring(from range: NSRange) -> NSAttributedString! {
        let all = shown as NSString
        guard reports, range.location >= 0, NSMaxRange(range) <= all.length else { return nil }
        return NSAttributedString(string: all.substring(with: range))
    }
    func setMarkedText(_ value: Any!, selectionRange: NSRange, replacementRange: NSRange) {
        if replacementRange.location != NSNotFound && marked.isEmpty { insertion = replacementRange.location }
        marked = (value as? NSAttributedString)?.string ?? (value as? String ?? "")
        markedSelection = selectionRange
    }
    func insertText(_ input: Any!, replacementRange: NSRange) {
        let value = input as! String
        attempts.append(value)
        var range = NSRange(location: place, length: 0)
        if replacementRange.location != NSNotFound, NSMaxRange(replacementRange) <= text.utf16.count {
            range = replacementRange
        }
        text = (text as NSString).replacingCharacters(in: range, with: value)
        let end = range.location + value.utf16.count
        insertion = end == text.utf16.count ? nil : end
        marked = ""
        afterInsert?()
    }
    func attributes(forCharacterIndex index: Int, lineHeightRectangle: NSRectPointer!) -> [AnyHashable: Any]! { [:] }
    func characterIndex(for point: NSPoint, tracking: IMKLocationToOffsetMappingMode, inMarkedRange: UnsafeMutablePointer<ObjCBool>!) -> Int { 0 }
    func validAttributesForMarkedText() -> [Any]! { [] }
    func overrideKeyboard(withKeyboardNamed: String!) {}
    func selectMode(_ modeIdentifier: String!) {}
    func supportsUnicode() -> Bool { true }
    func windowLevel() -> CGWindowLevel { 0 }
    func supportsProperty(_ property: TSMDocumentPropertyTag) -> Bool { false }
    func uniqueClientIdentifierString() -> String! { bundle }
    func string(from range: NSRange, actualRange: NSRangePointer!) -> String! { nil }
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer!) -> NSRect { .zero }
}

extension LimeMacCore.Document {
    /// A next-word list with these texts.
    func suggest(_ texts: [String], revision: UInt64) {
        suggest(texts.map { NextWords.Word(text: $0, before: 0, kind: 0) }, revision: revision)
    }
}
