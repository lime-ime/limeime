import AppKit
import Carbon
import InputMethodKit
import CandidateUI
import LimeMacCore

final class Client: TextClient {
    let target: IMKTextInput
    init(_ target: IMKTextInput) { self.target = target }
    var isSecure: Bool { IsSecureEventInputEnabled() }
    // IMK does not expose browser private-window state. Only the native
    // TextEdit document client is currently eligible for persistent context.
    var allowsContext: Bool { !isSecure && target.bundleIdentifier() == "com.apple.TextEdit" }
    private var lastInsertion: Int?
    private var markedCaret = 0
    var contextIsCurrent: Bool {
        guard let lastInsertion, allowsContext else { return true }
        let marked = target.markedRange()
        return marked.location != NSNotFound
            ? marked.location == lastInsertion
            : target.selectedRange() == NSRange(location: lastInsertion, length: 0)
    }
    private let replacement = NSRange(location: NSNotFound, length: NSNotFound)

    func mark(_ text: String, selection: NSRange, activeUnit: NSRange?) {
        guard !isSecure else { return }
        markedCaret = selection.location
        if let marked = InlineMarkedText.render(text, activeUnit: activeUnit) {
            target.setMarkedText(marked, selectionRange: selection, replacementRange: replacement)
        } else {
            target.setMarkedText(text, selectionRange: selection, replacementRange: replacement)
        }
    }

    func insert(_ text: String) -> Bool {
        guard !isSecure else { return false }
        markedCaret = 0
        guard allowsContext else {
            target.insertText(text, replacementRange: replacement)
            return !isSecure
        }
        let marked = target.markedRange()
        let start = marked.location != NSNotFound ? marked.location : target.selectedRange().location
        target.insertText(text, replacementRange: replacement)
        lastInsertion = nil
        guard allowsContext, start != NSNotFound else { return false }
        let length = text.utf16.count
        let (end, overflow) = start.addingReportingOverflow(length)
        guard !overflow, target.selectedRange() == NSRange(location: end, length: 0),
              target.attributedSubstring(from: NSRange(location: start, length: length))?.string == text,
              allowsContext else { return false }
        lastInsertion = end
        return true
    }

    func caret(at offset: Int? = nil) -> NSRect {
        let index = offset ?? markedCaret
        var rect = NSRect.zero
        _ = target.attributes(forCharacterIndex: index, lineHeightRectangle: &rect)
        if rect.height == 0, index > 0 {
            _ = target.attributes(forCharacterIndex: index - 1, lineHeightRectangle: &rect)
            if rect.height > 0 { rect.origin.x = rect.maxX }
        }
        return rect
    }
}

@objc(LimeInputController)
final class LimeInputController: IMKInputController {
    static var database: URL?
    private static var english = false
    private var document: Document?
    private var adapter: Client?
    private lazy var palette = Palette()
    private var notice: String?
    private var shiftTap = ShiftTap()
    private var canPresent = true
    private static let shiftedDigits: [Int: Character] = [
        kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3", kVK_ANSI_4: "4", kVK_ANSI_5: "5",
        kVK_ANSI_6: "6", kVK_ANSI_7: "7", kVK_ANSI_8: "8", kVK_ANSI_9: "9", kVK_ANSI_0: "0"
    ]

    private func start(_ input: IMKTextInput, options: Options = Preferences.options) {
        let client = Client(input)
        guard let file = Self.database, !client.isSecure, !Self.english else { return }
        do {
            let model = try Model(file: file, readOnly: true)
            let doc = Document(model: model, next: nil, options: options)
            doc.changed = { [weak self] in self?.render() }
            doc.beep = { NSSound.beep() }
            doc.notice = { [weak self] in self?.notice = $0 }
            adapter = client
            document = doc
        } catch { NSLog("LIME could not open the input database") }
    }

    private func render() {
        guard canPresent, let adapter, !adapter.isSecure, let document, document.page != nil || notice != nil
        else { palette.hide(); return }
        palette.present(document.page, notice: notice, at: adapter.caret(at: document.correctionAnchor), command: { [weak document, weak adapter] key, token in
            guard let adapter else { return }
            document?.candidateCommand(key, revision: token, client: adapter)
        }) { [weak document, weak adapter] index, token in
            guard let adapter else { return }
            document?.click(index, revision: token, client: adapter)
        }
        notice = nil
    }

    private func end(commit: Bool = true) {
        let previous = document
        let previousClient = adapter
        document = nil
        adapter = nil
        notice = nil
        shiftTap.cancel()
        if commit, let previousClient, previousClient.contextIsCurrent { previous?.finish(previousClient) }
        else { previous?.discard() }
        palette.hide()
    }

    override func activateServer(_ sender: Any!) {
        super.activateServer(sender)
        canPresent = true
        if let target = sender as? IMKTextInput, !hasClient(target) {
            end(commit: false)
            start(target)
        }
    }

    override func deactivateServer(_ sender: Any!) {
        end()
        super.deactivateServer(sender)
    }

    override func commitComposition(_ sender: Any!) { end() }

    override func hidePalettes() {
        canPresent = false
        shiftTap.cancel()
        palette.hide()
    }

    override func inputControllerWillClose() {
        end()
        super.inputControllerWillClose()
    }

    override func recognizedEvents(_ sender: Any!) -> Int {
        let events: NSEvent.EventTypeMask = Preferences.englishShortcut.observesShift
            ? [.keyDown, .flagsChanged] : .keyDown
        return Int(events.rawValue)
    }

    override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        guard let event, let input = sender as? IMKTextInput, !IsSecureEventInputEnabled() else {
            end(commit: false)
            return false
        }
        if adapter != nil, !hasClient(input) || adapter?.contextIsCurrent == false {
            end(commit: false)
        }
        let flags = event.modifierFlags.intersection([.control, .shift, .option, .command])
        if event.type == .flagsChanged {
            let side: ShiftTap.Side?
            switch Int(event.keyCode) {
            case kVK_Shift: side = .left
            case kVK_RightShift: side = .right
            default: side = nil
            }
            if shiftTap.changed(side: side, shift: flags.contains(.shift),
                                otherModifiers: !flags.subtracting(.shift).isEmpty,
                                shortcut: Preferences.englishShortcut) {
                toggleEnglish(input)
            }
            return false
        }
        guard event.type == .keyDown else { return false }
        shiftTap.cancel()
        canPresent = true
        let options = Preferences.options
        if event.keyCode == kVK_Space, flags == [.control, .shift] {
            if !event.isARepeat {
                let methods = Preferences.availableMethods
                let current = methods.firstIndex(of: options.method) ?? 0
                change(methods[(current + 1) % methods.count], input: input)
            }
            return true
        }
        if event.keyCode == kVK_Space, flags == [.control] {
            if !event.isARepeat { toggleEnglish(input) }
            return true
        }
        if event.keyCode == kVK_ANSI_Backslash {
            if flags == [.control] {
                if !event.isARepeat { openSettings(self) }
                return true
            }
            if flags == [.control, .shift] {
                if !event.isARepeat { toggleSimplified(input) }
                return true
            }
        }
        guard !Self.english else { return false }
        if document?.options != options {
            end()
            start(input, options: options)
        }
        guard let adapter, let document else { return false }
        if !flags.intersection([.control, .command, .option]).isEmpty {
            return document.handle(.pass, client: adapter)
        }
        if options.method == .dayi,
           let address = DayiAddressKey(physicalKey: event.keyCode,
                                        unmodified: flags.isEmpty && !event.modifierFlags.contains(.function)) {
            return document.handle(.dayiAddress(address), client: adapter)
        }
        let keys: [Int: Key] = [
            kVK_Return: .enter, kVK_ANSI_KeypadEnter: .enter, kVK_Space: .space,
            kVK_Escape: .escape, kVK_Delete: .backspace, kVK_ForwardDelete: .delete,
            kVK_LeftArrow: .left, kVK_RightArrow: .right, kVK_UpArrow: .up, kVK_DownArrow: .down,
            kVK_Home: .home, kVK_End: .end, kVK_PageUp: .pageUp, kVK_PageDown: .pageDown
        ]
        if let key = keys[Int(event.keyCode)] { return document.handle(key, client: adapter) }
        if flags.contains(.shift), let digit = Self.shiftedDigits[Int(event.keyCode)], document.page?.suggestions == true {
            return document.handle(.shiftedDigit(digit), client: adapter)
        }
        guard let char = event.characters?.first, char.isASCII, !char.isWhitespace else {
            return document.handle(.pass, client: adapter)
        }
        return document.handle(.character(char), client: adapter)
    }

    private func hasClient(_ input: IMKTextInput) -> Bool {
        guard let adapter else { return false }
        return adapter.target as AnyObject === input as AnyObject
    }

    private func announce(_ message: String, input: IMKTextInput?) {
        guard let input, !IsSecureEventInputEnabled() else { return }
        palette.present(nil, notice: message, at: Client(input).caret()) { _, _ in }
    }

    private func change(_ newMethod: InputMethod, input: IMKTextInput?) {
        guard Preferences.availableMethods.contains(newMethod) else { return }
        end()
        UserDefaults.standard.set(newMethod.rawValue, forKey: PreferenceKey.method)
        announce(newMethod.title, input: input)
    }

    private func toggleEnglish(_ input: IMKTextInput?) {
        end()
        Self.english.toggle()
        announce(Self.english ? "英數模式" : "中文模式", input: input)
    }

    private func toggleSimplified(_ input: IMKTextInput?) {
        end()
        let simplified = !Preferences.options.simplified
        UserDefaults.standard.set(simplified, forKey: PreferenceKey.simplified)
        announce(simplified ? "繁轉簡" : "不轉換", input: input)
    }

    @objc private func phonetic(_ sender: Any) { change(.phonetic, input: client()) }
    @objc private func array(_ sender: Any) { change(.array, input: client()) }
    @objc private func cangjie(_ sender: Any) { change(.cj, input: client()) }
    @objc private func dayi(_ sender: Any) { change(.dayi, input: client()) }
    @objc private func englishMode(_ sender: Any) { toggleEnglish(client()) }
    @objc private func simplifiedOutput(_ sender: Any) { toggleSimplified(client()) }
    @objc private func openSettings(_ sender: Any) {
        end()
        SettingsWindow.show()
    }

    @objc private func toggleSmart(_ sender: Any) {
        end()
        let mode: SelectionMode = Preferences.options.smart ? .manual : .smart
        UserDefaults.standard.set(mode.rawValue, forKey: PreferenceKey.selection)
    }

    override func menu() -> NSMenu! {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let options = Preferences.options
        for (method, action) in zip(InputMethod.allCases, [#selector(phonetic), #selector(array), #selector(cangjie), #selector(dayi)]) {
            let enabled = Preferences.availableMethods.contains(method)
            let title = enabled ? method.title : "大易（未安裝碼表）"
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.isEnabled = enabled
            item.state = method == options.method ? .on : .off
        }
        menu.addItem(.separator())
        let actions = [
            ("智慧選字", #selector(toggleSmart), options.smart),
            ("英數模式", #selector(englishMode), Self.english),
            ("繁轉簡", #selector(simplifiedOutput), options.simplified)
        ]
        for (title, action, enabled) in actions {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.state = enabled ? .on : .off
        }
        menu.addItem(.separator())
        let settings = menu.addItem(withTitle: "設定…", action: #selector(openSettings), keyEquivalent: "")
        settings.target = self
        return menu
    }
}
