import Foundation
import CLime

/// One document per client. A new key, focus loss or nested edit invalidates
/// both mouse actions and pending next-word requests from the previous state.
public final class Document {
    private enum List { case preview, converted, next, correction }
    private let model: Model
    private let next: NextWords?
    private let save: (Learning) -> Void
    private let keyboard: Keyboard
    public let options: Options
    private var list: List = .preview
    private var words: [String] = []
    private var selected = 0
    private var expanded = false
    private var markedText = ""
    private var markedSelection = NSRange(location: 0, length: 0)
    private var markedUnit: NSRange?
    private var pending: UInt64 = 0
    private var context = ""
    private var smart: SmartBuffer?
    private(set) var code = ""
    public private(set) var revision: UInt64 = 0
    public var changed: (() -> Void)?
    public var notice: ((String) -> Void)?
    public var beep: (() -> Void)?

    public convenience init(model: Model, next: NextWords?, options: Options) {
        let file = model.file
        self.init(model: model, next: next, options: options) { learning in
            Self.writer.async {
                if let writer = try? Model(file: file) { _ = learning.write(to: writer) }
            }
        }
    }
    private static let writer = DispatchQueue(label: "org.limeime.LIME.learning", qos: .utility)

    init(model: Model, next: NextWords?, options: Options, save: @escaping (Learning) -> Void) {
        self.model = model
        self.next = model.readOnly ? nil : next
        self.options = options
        self.save = save
        keyboard = Keyboard(options, model: model)
    }

    public var page: Page? {
        guard !words.isEmpty else { return nil }
        return Page(words: words, keys: list == .next ? Array("1234567890") : keyboard.keys,
                    selected: selected, expanded: expanded,
                    horizontal: options.horizontal, suggestions: list == .next, revision: revision)
    }

    public var active: Bool { !code.isEmpty || smart != nil || !words.isEmpty }
    public var correctionAnchor: Int? { list == .correction ? markedUnit?.location : nil }

    private func canEdit(_ client: TextClient) -> Bool {
        !client.isSecure && (model.readOnly || client.allowsContext)
    }

    private func invalidate() {
        revision &+= 1
        pending = 0
    }

    private func show(_ results: [String] = [], as kind: List = .preview, at index: Int = 0) {
        list = kind
        words = results
        selected = results.indices.contains(index) ? index : 0
        expanded = false
    }

    private func clear() {
        show()
        code = ""
        smart = nil
    }

    public func discard() {
        invalidate()
        clear()
        context = ""
        markedText = ""
        markedUnit = nil
        changed?()
    }

    public func finish(_ client: TextClient) {
        guard canEdit(client), pending == 0 else { discard(); return }
        invalidate()
        if let smart { commit(smart.text, client, offerNext: false, learning: smart.learning()) }
        clear()
        context = ""
        refresh(client)
    }

    private func refresh(_ client: TextClient) {
        guard canEdit(client) else { discard(); return }
        let reading = keyboard.display(code)
        let text = smart?.text ?? ""
        let caret = smart?.caret ?? 0
        let output = String(decoding: text.utf16.prefix(caret), as: UTF16.self) + reading +
                     String(decoding: text.utf16.dropFirst(caret), as: UTF16.self)
        let selection = NSRange(location: caret + reading.utf16.count, length: 0)
        let activeUnit = (smart?.activeRange).map { range in
            let offset = caret <= range.location ? reading.utf16.count : 0
            return NSRange(location: range.location + offset, length: range.length)
        }
        if markedText != output || (!output.isEmpty && (markedSelection != selection || markedUnit != activeUnit)) {
            markedText = output
            markedSelection = selection
            markedUnit = activeUnit
            client.mark(output, selection: selection, activeUnit: activeUnit)
        }
        changed?()
    }

    private func output(_ text: String) -> String {
        guard options.simplified else { return text }
        var converted = [UInt16](repeating: 0, count: text.utf16.count)
        var length = 0
        let status = text.withText {
            lime_han_convert_words_utf16(Int32(LIME_HAN_TO_SIMPLIFIED), $0.data, $0.size, &converted, $0.size, &length)
        }
        return status.code == LIME_OK ? String(decoding: converted.prefix(length), as: UTF16.self) : text
    }

    private func insert(_ text: String, _ client: TextClient, learning: Learning?) -> Bool {
        guard !text.isEmpty, canEdit(client) else { return false }
        let id = lime_session_begin()
        pending = id
        let accepted = client.insert(output(text))
        guard lime_session_finish(&pending, id, accepted ? 1 : 0) == 1,
              canEdit(client) else { context = ""; return false }
        markedText = ""
        markedUnit = nil
        guard !model.readOnly, client.allowsContext else { return true }
        if let learning { save(learning) }
        context = String((context + text).suffix(64))
        return true
    }

    private func commit(_ text: String, _ client: TextClient, offerNext: Bool = true, learning: Learning? = nil) {
        let previousMark = markedText
        let token = revision
        clear()
        guard insert(text, client, learning: learning) else {
            // On a rejected commit, refresh clears any abandoned mark.
            if revision == token, canEdit(client) { markedText = previousMark }
            return
        }
        guard offerNext, !options.smart, let next else { return }
        next.request(context, last: text.unicodeScalars.count) { [weak self, weak client] results in
            guard let self, let client, self.revision == token, self.canEdit(client),
                  client.allowsContext, client.contextIsCurrent else { return }
            self.suggest(results, revision: token)
        }
    }

    func suggest(_ results: [String], revision token: UInt64) {
        guard revision == token, !active, !model.readOnly else { return }
        show(results, as: .next)
        changed?()
    }

    private func error(_ message: String = "組字錯誤") {
        beep?()
        notice?(message)
    }

    private func append(_ candidates: [String], key: String, kind: SmartBuffer.Kind = .normal,
                        picked: UInt32? = nil, client: TextClient) {
        guard let buffer = smart ?? SmartBuffer(model: model, phonetic: options.method == .phonetic, before: context)
        else { error(); return }
        if buffer.count >= options.smartRetention, client.allowsContext {
            let token = revision
            buffer.release { insert($0, client, learning: $1) }
            guard revision == token, canEdit(client) else { return }
        }
        guard buffer.insert(key: key, words: candidates, kind: kind, picked: picked) else { error(); return }
        smart = buffer
        code = ""
        show()
        if buffer.count > LimeDeskMaximumUnits {
            commit(buffer.text, client, learning: buffer.learning())
        }
    }

    private func selectLiteral(_ word: String, _ client: TextClient) {
        if options.smart {
            append([word], key: "", kind: .literal, picked: 0, client: client)
        } else {
            commit(word, client)
        }
    }

    private func convert(_ client: TextClient, symbols: Bool = false) {
        let method = options.method
        let results = options.array30
            ? model.array(code, extensions: options.arrayScope.rawValue)
            : model.words(symbols && method == .phonetic ? "phonetic_symbol" : options.table, code)
        guard !results.isEmpty else {
            error()
            if method != .phonetic || symbols { code = "" }
            show()
            return
        }
        let literal = symbols || (options.array30 && code.hasSuffix("'")) || code.contains(where: { "*?".contains($0) })
        if options.smart && !literal {
            append(results, key: options.keyPrefix + code, client: client)
        } else if results.count == 1 {
            specialHint(results[0])
            selectLiteral(results[0], client)
        } else {
            show(results, as: .converted, at: literal ? 0 : preselect(results))
        }
    }

    private func preselect(_ candidates: [String]) -> Int {
        guard options.selection == .preselect, !model.readOnly, !context.isEmpty,
              let buffer = SmartBuffer(model: model, phonetic: options.method == .phonetic, before: context),
              buffer.insert(key: options.keyPrefix + code, words: Array(candidates.prefix(keyboard.keys.count)))
        else { return 0 }
        return buffer.firstSelection
    }

    private func preview() {
        guard options.method == .array, !code.isEmpty else { show(); return }
        if options.array40 {
            let pattern = code.contains(where: { "*?".contains($0) }) ? code : code + "*"
            show(model.words(options.table, pattern))
        } else {
            show(model.array(code, mode: LimeDeskArrayPreview, extensions: options.arrayScope.rawValue))
        }
    }

    private func select(_ index: Int, _ client: TextClient) {
        guard page?.enabled(index) == true else { error("無此選字"); return }
        if list == .correction {
            if smart?.choose(index) != true { error() }
            show()
        } else if list == .next {
            commit(words[index], client)
        } else {
            specialHint(words[index])
            if options.smart, list == .preview, options.array30, code.count <= 2,
               !code.contains("*"), !code.contains("?") {
                var keep = [UInt32](repeating: 0, count: words.count)
                var picked: UInt32 = 0
                let count = withTexts(words) { texts in
                    lime_session_slot(texts, texts.count, 1, index, &keep, &picked)
                }
                guard count > 0 else { error("無此選字"); return }
                let candidates = keep.prefix(count).map { words[Int($0)] }
                append(candidates, key: options.keyPrefix + code, kind: .shortCode, picked: picked, client: client)
            } else {
                selectLiteral(words[index], client)
            }
        }
    }

    private func specialHint(_ word: String) {
        guard options.array30, !code.hasSuffix("'"), word.count == 1 else { return }
        let hint = model.array(word, mode: LimeDeskArraySpecialWord)
        if hint.count == 1, hint[0] != code { notice?("特別碼  " + keyboard.display(hint[0])) }
    }

    public func click(_ index: Int, revision token: UInt64, client: TextClient) {
        guard canEdit(client), pending == 0 else { discard(); return }
        guard revision == token, page?.range.contains(index) == true else { return }
        if !client.contextIsCurrent { discard(); return }
        invalidate()
        select(index, client)
        refresh(client)
    }

    public func candidateCommand(_ key: Key, revision token: UInt64, client: TextClient) {
        guard revision == token, page != nil else { return }
        _ = handle(key, client: client)
    }

    private func navigate(_ key: Key) -> Bool {
        guard let page else { return false }
        let stride = page.keys.count
        let next: Int
        switch key {
        case .toggleCandidates where options.horizontal && words.count > stride:
            expanded.toggle()
            return true
        case .down where options.horizontal && !expanded && words.count > stride:
            expanded = true
            return true
        case .left: next = selected - (options.horizontal || list == .correction ? 1 : stride)
        case .right: next = selected + (options.horizontal || list == .correction ? 1 : stride)
        case .up: next = selected - (options.horizontal ? page.columns : 1)
        case .down: next = selected + (options.horizontal ? page.columns : 1)
        case .pageUp: next = selected - (expanded ? page.columns * 5 : stride)
        case .pageDown: next = selected + (expanded ? page.columns * 5 : stride)
        case .home: next = page.range.lowerBound
        case .end: next = page.range.upperBound - 1
        case .escape where expanded:
            expanded = false
            return true
        default: return false
        }
        selected = min(max(0, next), words.count - 1)
        return true
    }

    @discardableResult
    public func handle(_ input: Key, client: TextClient) -> Bool {
        guard canEdit(client), pending == 0 else { discard(); return false }
        invalidate()
        defer { refresh(client) }
        if !client.contextIsCurrent {
            context = ""
            if list == .next { show() }
        }
        var key = input
        if case .dayiAddress(let address) = key {
            guard options.method == .dayi else { return false }
            if list == .converted || list == .correction {
                guard keyboard.keys.contains(address.rawValue) else { return false }
                key = .character(address.rawValue)
            } else {
                let suffix = address.output(symbols: options.dayi.addressSymbols)
                let text = (smart?.text ?? "") + suffix
                commit(text, client, offerNext: false, learning: smart?.learning())
                return true
            }
        }
        if list == .next {
            if case .shiftedDigit(let digit) = key, let page, let place = page.keys.firstIndex(of: digit) {
                select(page.start + place, client)
                return true
            }
            if key == .toggleCandidates { return navigate(key) }
            show()
        }
        if navigate(key) { return true }
        if list == .correction || list == .converted {
            switch key {
            case .escape, .backspace, .delete: code = ""; show(); return true
            case .enter: select(selected, client); return true
            case .space:
                if options.method == .phonetic {
                    let start = page?.range.upperBound ?? words.count
                    selected = start < words.count ? start : 0
                } else if options.method == .dayi, let page {
                    select(page.shortcutStart, client)
                } else { select(selected, client) }
                return true
            case .character(let digit) where keyboard.keys.contains(digit):
                if let page, let slot = keyboard.keys.firstIndex(of: digit), slot < page.shortcutCount {
                    select(page.shortcutStart + slot, client)
                }
                return true
            case .character:
                select(selected, client)
            default: break
            }
        }
        switch key {
        case .escape where active, .delete where !code.isEmpty:
            if active { clear(); return true }
        case .backspace where !code.isEmpty:
            code.removeLast()
            preview()
            return true
        case .enter, .space:
            if !code.isEmpty { convert(client); return true }
            if let smart { commit(smart.text, client, learning: smart.learning()); return true }
        case .character(let key):
            if character(key, client) { return true }
        default: break
        }
        if let smart, code.isEmpty {
            switch key {
            case .backspace, .delete:
                if !smart.erase(forward: key == .delete) { error() }
                if smart.count == 0 { self.smart = nil }
                return true
            case .home, .end, .left, .right:
                smart.move([Key.home, .end, .left, .right].firstIndex(of: key)!)
                return true
            case .down:
                let position = smart.openMenu()
                show(smart.menu.map(\.text), as: .correction, at: position)
                return true
            default: break
            }
        }
        if let smart { commit(smart.text, client, offerNext: false, learning: smart.learning()) }
        clear()
        context = ""
        return false
    }

    private func character(_ key: Character, _ client: TextClient) -> Bool {
        let method = options.method
        if method == .phonetic, code.isEmpty, keyboard.symbolKeys.contains(key) {
            code = String(key)
            convert(client, symbols: true)
            return true
        }
        if method == .array, !code.isEmpty {
            let array30Symbol = options.array30 && key.isNumber && (code == "w" || code == "hg")
            let array40Symbol = options.array40 && "'[]-=".contains(key) && (code == "h" || code == "8")
            if array30Symbol || array40Symbol {
                code.append(key)
                convert(client, symbols: true)
                return true
            }
            if let slot = keyboard.keys.firstIndex(of: key), let page {
                select(page.start + slot, client)
                return true
            }
            if options.array30, key == "'" {
                code.append(key)
                convert(client)
                return true
            }
        }
        let wildcard = key == "?" || (method != .phonetic && key == "*")
        if wildcard && code.isEmpty { return false }
        guard wildcard || keyboard.names[key] != nil else { return !code.isEmpty }
        if method == .phonetic {
            let newCode = keyboard.syllable(code, adding: key)
            guard !newCode.isEmpty, newCode.count <= 4 else { error(); return true }
            code = newCode
            if keyboard.endKeys.contains(key) { convert(client) }
        } else {
            guard code.count < (options.array40 || method == .dayi ? 4 : 5)
            else { error("已達最大碼長"); return true }
            code.append(key)
            preview()
        }
        return true
    }
}
