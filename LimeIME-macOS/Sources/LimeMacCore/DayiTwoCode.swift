import Foundation
import LimeCoreC

/// 大易二碼模式. docs/LIME_CORE_DAYI2.md of lime-core defines it, and lime-core decides what each key does.
extension Document {
    /// The number of candidates that the selection keys reach now. Zero if the list is not visible.
    private func shownCount(keypad: Bool) -> Int {
        guard list == .twoCode, let page else { return 0 }
        // With 即時選字 the selection keys take no emoji. The keypad does.
        let reached = keypad || listOpened ? words.count : wordCount
        return max(0, min(page.shortcutCount, reached - page.shortcutStart))
    }

    func handleTwoCode(_ input: Key, _ client: TextClient) -> Bool {
        var state = LimeDeskTwoKeyState(open: code.unicodeScalars.first?.value ?? 0,
                                        text: (smart?.count ?? 0) > 0 ? 1 : 0,
                                        page: UInt32(shownCount(keypad: false)), opened: listOpened ? 1 : 0,
                                        live: options.dayiTwoCodeLiveList ? 1 : 0)
        let key: Int
        var value: UInt32 = 0
        func printed(_ character: Character) -> UInt32? {
            guard let scalar = character.unicodeScalars.first, scalar.value > 32, scalar.value < 127 else { return nil }
            return scalar.value
        }
        switch input {
        case .character(let character):
            guard let scalar = printed(character) else { return leave(client) }
            value = scalar
            key = LimeDeskTwoKeyChar
        case .dayiAddress(let address):
            value = printed(address.rawValue) ?? 0
            key = LimeDeskTwoKeyChar
        case .space: value = 32; key = LimeDeskTwoKeyChar
        // A keypad digit is a code key. The other keypad keys only type themselves.
        case .keypad(let character, _):
            if let digit = character.wholeNumberValue {
                state.page = UInt32(shownCount(keypad: true))
                value = UInt32(digit)
                key = LimeDeskTwoKeyKeypad
            } else {
                guard let scalar = printed(character) else { return leave(client) }
                value = scalar
                key = LimeDeskTwoKeyTyped
            }
        case .enter: key = LimeDeskTwoKeyEnter
        case .escape: key = LimeDeskTwoKeyEscape
        case .backspace: key = LimeDeskTwoKeyBackspace
        case .delete: key = LimeDeskTwoKeyDelete
        case .home: key = LimeDeskTwoKeyHome
        case .end: key = LimeDeskTwoKeyEnd
        case .left: key = LimeDeskTwoKeyLeft
        case .right: key = LimeDeskTwoKeyRight
        case .tab: key = LimeDeskTwoKeyTab
        case .up: key = LimeDeskTwoKeyUp
        case .down: key = LimeDeskTwoKeyDown
        // As DIME 2, the page keys turn the page and do not open a hidden list.
        case .pageUp: key = LimeDeskTwoKeyUp; state.live = 1
        case .pageDown: key = LimeDeskTwoKeyDown; state.live = 1
        // As DIME 2, with Shift or Caps Lock these keys leave the list as it is.
        case .idleArrow: key = LimeDeskTwoKeyUp; state.page = 0; state.live = 1
        case .shiftedDigit, .candidatePage, .toggleCandidates, .pass: return leave(client)
        }
        return perform(lime_dayi2_key(state, Int32(key), value), client)
    }

    /// The application gets the key. A text ends before it, without the learning of Return.
    func leave(_ client: TextClient) -> Bool {
        if let smart { commit(smart.text, client, offerNext: false, learning: smart.learning()) }
        clear()
        context = ""
        client.forgetCaret()
        return false
    }

    private func perform(_ action: LimeDeskTwoKeyAction, _ client: TextClient) -> Bool {
        let typed = Unicode.Scalar(action.value).map { String(Character($0)) } ?? ""
        switch Int(action.kind) {
        case LimeDeskTwoKeyActionKindPass:
            clear()
            context = ""
            client.forgetCaret()
            return false
        case LimeDeskTwoKeyActionKindBeep:
            warn()
        case LimeDeskTwoKeyActionKindOpen:
            // The list of the text stays visible and takes no key.
            guard makeRoom(client) else { break }
            code = typed
        case LimeDeskTwoKeyActionKindConvert:
            convertTwoCode(code + typed)
        case LimeDeskTwoKeyActionKindConvertOne:
            convertTwoCode(code)
        case LimeDeskTwoKeyActionKindInsert:
            guard makeRoom(client) else { break }
            // DayiTwoCode.cpp:325: the typed mark is full width in 全形.
            appendTwoCode([fullWidth ? FullHalfMode.widen(typed) : typed], key: "", punctuation: true)
        case LimeDeskTwoKeyActionKindSend:
            if let smart { commit(smart.text, client, offerNext: false, learning: smart.learning(sent: true)) }
        case LimeDeskTwoKeyActionKindClearCode:
            showTwoCode()
        case LimeDeskTwoKeyActionKindDeleteBefore:
            if smart?.erase(forward: false) == true { showTwoCode() }
        case LimeDeskTwoKeyActionKindDeleteAt:
            if smart?.erase(forward: true) == true { showTwoCode() }
        case LimeDeskTwoKeyActionKindMove:
            if smart?.move(Int(action.value)) == true { showTwoCode() }
        case LimeDeskTwoKeyActionKindBoundary:
            if smart?.boundary() == true { showTwoCode() }
        case LimeDeskTwoKeyActionKindSelect:
            if let page { selectTwoCode(page.shortcutStart + Int(action.value), client) }
        case LimeDeskTwoKeyActionKindNextPage:
            guard let page else { break }
            selected = page.range.upperBound < words.count ? page.range.upperBound : 0
        case LimeDeskTwoKeyActionKindPreviousPage:
            // The first page stays.
            guard let page, page.range.lowerBound > 0 else { break }
            selected = max(0, page.range.lowerBound - (expanded ? page.columns * 5 : page.keys.count))
        case LimeDeskTwoKeyActionKindShowList, LimeDeskTwoKeyActionKindHideList:
            listOpened = Int(action.kind) == LimeDeskTwoKeyActionKindShowList
            showTwoCode()
        default:
            break
        }
        return true
    }

    /// The candidates of a code: its mark first, then the characters. The symbols of "=" come from the table of
    /// Windows in DIME 2, which LIME for macOS does not have.
    func twoCodeWords(_ code: String) -> [String] {
        var found: [String] = []
        if let mark = Unicode.Scalar(code.withText { lime_dayi2_mark($0) }), mark.value != 0 {
            found.append(String(Character(mark)))
        }
        if code.first != "=" {
            let keeps = options.charsetFilter?.keeps
            found += model.dayiTwoCode(code).filter { keeps?("", $0) ?? true }
        }
        var seen = Set<String>()
        return found.filter { seen.insert($0).inserted }
    }

    private func convertTwoCode(_ keys: String) {
        let found = twoCodeWords(keys)
        code = ""
        // A code without a character is always cleared, whatever 錯誤組字時清除字根 says.
        guard let first = found.first else {
            error()
            showTwoCode()
            return
        }
        let single = first.unicodeScalars.count == 1
        // The choices of the two-key codes are learned apart from those of the full codes.
        appendTwoCode(found, key: single && keys.first != "=" ? "#e/" + keys : "", punctuation: !single && found.count == 1)
    }

    private func appendTwoCode(_ candidates: [String], key: String, punctuation: Bool) {
        guard let buffer = smart ?? SmartBuffer(model: model, phonetic: false, before: context, twoKey: true),
              buffer.insert(key: key, words: candidates, punctuation: punctuation)
        else { error(); return }
        smart = buffer
        code = ""
        showTwoCode()
    }

    /// Before a new character, send the first phrase of a full text. False: the application did not take the text.
    private func makeRoom(_ client: TextClient) -> Bool {
        guard let buffer = smart, buffer.count >= options.smartRetention else { return true }
        let token = revision
        let released = buffer.release { insert($0, client, learning: $1) }
        guard revision == token, !client.isSecure else { return false }
        // A phrase that cannot go out alone stays, up to the largest text. The insertion point can be before the end.
        let largest = LimeDeskMaximumUnits + (buffer.cursor &+ 1 < buffer.count ? 1 : 0)
        guard !released, buffer.count >= largest else { return true }
        commit(buffer.text, client, offerNext: false, learning: buffer.learning())
        return smart == nil
    }

    /// Show the text and the list of the character at the cursor. This clears an open code.
    func showTwoCode() {
        code = ""
        guard let smart, smart.count > 0 else {
            clear()
            return
        }
        guard !smart.targetIsMark, listOpened || options.dayiTwoCodeLiveList else {
            listOpened = false
            show()
            return
        }
        let position = smart.openMenu()
        show(smart.menu.isEmpty ? smart.targetWords : smart.menu.map(\.text), as: .twoCode, at: position)
        guard words.indices.contains(selected) else { return }
        emojiRange = smart.range(ofCandidate: selected)
        addEmoji(words[selected])
    }

    /// A selection by a key or by the mouse. It teaches at once.
    func selectTwoCode(_ index: Int, _ client: TextClient) {
        // With an open code the list takes nothing.
        guard code.isEmpty, let smart else { return }
        if index >= wordCount {
            guard smart.replace(emojiRange, withEmoji: words[index]) else { error(); return }
            listOpened = false
            showTwoCode()
            return
        }
        let (chosen, learning) = smart.chooseTwoKey(index)
        guard chosen else { error(); return }
        listOpened = false
        showTwoCode()
        if let learning, !client.isSecure { save(learning) }
    }
}
