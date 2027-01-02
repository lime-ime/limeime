import Foundation
import LimeCoreC

/// One document per client. A new key, focus loss or nested edit invalidates
/// both mouse actions and pending next-word requests from the previous state.
public final class Document {
    enum List { case preview, converted, next, correction, twoCode }
    let model: Model
    private let next: NextWords?
    let save: (Learning) -> Void
    let keyboard: Keyboard
    public let options: Options
    var list: List = .preview
    var words: [String] = []
    var selected = 0
    var expanded = false
    var browsing = false
    /// The words of the typed code at the start of the list that follows the typing.
    private var exact: [String] = []
    /// The emoji at the end of the list, and the word of the sentence that one of them replaces.
    private(set) var emojiCount = 0
    var emojiRange = 0..<0
    var wordCount: Int { words.count - emojiCount }
    /// The last word went out by 打滿四碼自動上字, so a Space directly after it does nothing.
    private var skipSpace = false
    private var markedText = ""
    private var markedSelection = NSRange(location: 0, length: 0)
    private var markedUnit: NSRange?
    private var pending: UInt64 = 0
    var context = ""
    private var lastCommit = ""
    private var suggestions: [NextWords.Word] = []
    var smart: SmartBuffer?
    var code = "" {
        didSet { if oldValue.isEmpty && !code.isEmpty { codeSerial &+= 1 } }
    }
    /// A new code has a new number.
    public private(set) var codeSerial = 0
    public var hasCode: Bool { !code.isEmpty }
    /// The length of the text of the open sentence after the open code, as the application gets it.
    public var tailLength: Int {
        guard hasCode, let smart else { return 0 }
        return output(String(decoding: smart.text.utf16.dropFirst(smart.caret), as: UTF16.self)).utf16.count
    }
    /// 二碼模式 with 即時選字 off: ↓ opened the list.
    var listOpened = false
    /// 全形. The controller sets it, because Shift-Space changes it between keys.
    public var fullWidth = false
    /// Caps Lock is on. The controller sets it, as `fullWidth`.
    public var capsLock = false
    public private(set) var revision: UInt64 = 0
    public var changed: (() -> Void)?
    public var notice: ((String) -> Void)?
    public var beep: (() -> Void)?
    /// The last notice stays until the next key, as the code notices of DIME 2 do.
    public private(set) var noticeStays = false
    /// The time of the last error notice, as DIME 2 has it.
    public private(set) var noticeSeconds = 1.0

    /// Learning is written at once on the typing thread, or waits in LearningQueue while the file is busy.
    public convenience init(model: Model, next: NextWords?, options: Options) {
        self.init(model: model, next: next, options: options) { [model] learning in LearningQueue.shared.save(learning, to: model) }
    }

    init(model: Model, next: NextWords?, options: Options, save: @escaping (Learning) -> Void) {
        self.model = model
        self.next = next
        self.options = options
        self.save = save
        keyboard = Keyboard(options, model: model)
    }

    public var page: Page? {
        guard !words.isEmpty else { return nil }
        var page = Page(words: words, keys: list == .next ? Array("1234567890") : keyboard.keys,
                        selected: selected, expanded: expanded,
                        horizontal: options.horizontal, suggestions: list == .next, revision: revision,
                        marked: list != .next || browsing)
        // 二碼模式 with 即時選字: the selection keys give marks, so the keypad takes the emoji.
        if list == .twoCode && !listOpened && emojiCount > 0 { page.keypadFrom = wordCount }
        // The lists in which `handle` turns the page with Space.
        let follows = list == .preview && !code.isEmpty
            && (options.array40 || options.live || code.contains(where: { "*?".contains($0) }))
        page.spaceTakes = !(options.spacePages && wordCount > keyboard.keys.count
            && (list == .correction || list == .converted || follows))
        return page
    }

    public var active: Bool { !code.isEmpty || smart != nil || !words.isEmpty }
    public var correctionAnchor: Int? { list == .correction || list == .twoCode ? markedUnit?.location : nil }

    /// Focus or caret changed: the text that LIME committed is no longer the text before the caret.
    public func resetContext(_ client: TextClient) {
        context = ""
        client.forgetCaret()
        skipSpace = false
        if list == .next {
            invalidate()
            show()
            changed?()
        }
    }

    /// Before a new composition, take the text of the application where it reports it.
    private func syncContext(_ client: TextClient) {
        if client.caretMoved { resetContext(client) }
        guard code.isEmpty, smart == nil, words.isEmpty || list == .next, let text = client.precedingText else { return }
        // The model is 繁體. With 繁轉簡 the application has other characters than LIME's own text.
        if !options.simplified || context.isEmpty { context = String(text.suffix(64)) }
    }

    private func invalidate() {
        revision &+= 1
        pending = 0
        noticeStays = false
    }

    func show(_ results: [String] = [], as kind: List = .preview, at index: Int = 0) {
        list = kind
        words = results
        selected = results.indices.contains(index) ? index : 0
        expanded = false
        browsing = false
        exact = []
        emojiCount = 0
    }

    /// The emoji of a word come after all candidates, so the keys of the words stay.
    func addEmoji(_ word: String?) {
        guard options.emoji, let word, !words.isEmpty else { return }
        let found = EmojiList.find(word, database: model.file)
        words += found
        emojiCount = found.count
    }

    func clear() {
        show()
        code = ""
        smart = nil
        listOpened = false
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
        // A callback during an insertion must not send the text again.
        guard pending == 0 else { return }
        guard !client.isSecure else { discard(); return }
        invalidate()
        if let smart { commit(smart.text, client, offerNext: false, learning: smart.learning()) }
        clear()
        context = ""
        refresh(client)
    }

    private func refresh(_ client: TextClient) {
        guard !client.isSecure else { discard(); return }
        let reading = keyboard.display(code)
        let text = smart?.text ?? ""
        let caret = smart?.caret ?? 0
        let output = String(decoding: text.utf16.prefix(caret), as: UTF16.self) + reading +
                     String(decoding: text.utf16.dropFirst(caret), as: UTF16.self)
        let selection = NSRange(location: caret + reading.utf16.count, length: 0)
        let activeUnit = smart?.activeRange.map { range in
            NSRange(location: range.location + (caret <= range.location ? reading.utf16.count : 0), length: range.length)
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

    /// As in DIME 2, a text that LIME sends is committed. LIME does not read it back.
    func insert(_ text: String, _ client: TextClient, learning: Learning?) -> Bool {
        guard !text.isEmpty, !client.isSecure else { return false }
        let id = lime_session_begin()
        pending = id
        let sent = client.insert(output(text))
        guard lime_session_finish(&pending, id, sent ? 1 : 0) == 1, !client.isSecure else { context = ""; return false }
        markedText = ""
        markedUnit = nil
        if let learning { save(learning) }
        context = String((context + text).suffix(64))
        lastCommit = text
        return true
    }

    func commit(_ text: String, _ client: TextClient, offerNext: Bool = true, learning: Learning? = nil,
                        pick: Learning.Pick? = nil, record: Learning? = nil) {
        let previousMark = markedText
        let token = revision
        clear()
        guard insert(text, client, learning: learning) else {
            // On a rejected commit, refresh clears any abandoned mark.
            if revision == token, !client.isSecure { markedText = previousMark }
            return
        }
        // DIME 2: without 聯想字詞 only 聯想預選 still learns the next words (KeyHandler.cpp:635-638).
        if let pick, options.suggestNext || options.selection == .preselect { save(Learning(pick: pick)) }
        if let record { save(record) }
        guard offerNext, !options.smart, options.suggestNext, let next else { return }
        next.request(context, last: text.unicodeScalars.count) { [weak self, weak client] results in
            guard let self, let client, self.revision == token, !client.isSecure, !client.caretMoved else { return }
            self.suggest(results, revision: token)
        }
    }

    func suggest(_ results: [NextWords.Word], revision token: UInt64) {
        guard revision == token, !active else { return }
        suggestions = results
        show(results.map(\.text), as: .next)
        changed?()
    }

    /// A composition error of DIME 2 (DIME.cpp, DoBeep): the sound, and 錯誤組字.
    func error(_ message: String = "錯誤組字", seconds: Double = 1) {
        warn()
        guard options.errorNotice else { return }
        noticeSeconds = seconds
        notice?(message)
    }

    /// A warning of DIME 2 has only the sound.
    func warn() {
        if options.errorSound { beep?() }
    }

    private func append(_ candidates: [String], key: String, kind: SmartBuffer.Kind = .normal,
                        picked: UInt32? = nil, client: TextClient) {
        guard let buffer = smart ?? SmartBuffer(model: model, phonetic: options.method == .phonetic, before: context)
        else { error(); return }
        if buffer.count >= options.smartRetention {
            let token = revision
            buffer.release { insert($0, client, learning: $1) }
            guard revision == token, !client.isSecure else { return }
        }
        guard buffer.insert(key: key, words: candidates, kind: kind, picked: picked) else { error(); return }
        smart = buffer
        code = ""
        show()
        if buffer.count > LimeDeskMaximumUnits {
            commit(buffer.text, client, learning: buffer.learning())
        }
    }

    private func selectLiteral(_ word: String, _ client: TextClient, record: Learning? = nil, wildcard: String? = nil) {
        // 僅接受輸入特別碼 starts no sentence (KeyHandler.cpp:937). Only a symbol code has a digit.
        if options.smart && (smart != nil || !specialOnly || code.contains(where: \.isNumber)) {
            // DIME 2 shows no code for a word that joins a sentence.
            if smart == nil { _ = showCodes(word, wildcard: wildcard) }
            append([word], key: "", kind: .literal, picked: 0, client: client)
        } else if showCodes(word, wildcard: wildcard) {
            commit(word, client, pick: Learning.Pick(before: context, word: word), record: record)
        } else {
            warn()
            clear()
        }
    }

    private var specialOnly: Bool { options.array30 && options.arraySpecialOnly }

    private var isWildcard: Bool { code.contains(where: { "*?".contains($0) }) }

    /// The codes that DIME 2 shows for a word that it sends (CandidateHandler.cpp:620-672): those of 反查輸入字根, or without
    /// it the complete code of a wildcard, and the 特別碼. False: 僅接受輸入特別碼 rejects the word.
    private func showCodes(_ word: String, wildcard: String? = nil) -> Bool {
        var lines: [String] = []
        var accepted = true
        if let source = options.reverseLookup {
            if let codes = reverseCodes(word, source) { lines.append(codes) }
        } else if let wildcard {
            lines.append(keyboard.display(wildcard))
        }
        if options.array30 && (options.arraySpecialHint || options.arraySpecialOnly) && !typedSpecialCode(word) {
            let hint = model.array(word, mode: LimeDeskArraySpecialWord)
            if hint.count == 1 {
                lines.append("特別碼  " + keyboard.display(hint[0]))
                accepted = !options.arraySpecialOnly
            }
        }
        if !lines.isEmpty {
            noticeStays = true
            notice?(lines.joined(separator: "\n"))
        }
        return accepted
    }

    /// The two typed keys are the 特別碼 of this word alone (CompositionProcessorEngine.cpp:808-842).
    private func typedSpecialCode(_ word: String) -> Bool {
        guard code.utf16.count == 2, !isWildcard else { return false }
        let special = model.array(code, mode: LimeDeskArraySpecial)
        return special.count == 1 && special[0].utf16.first == word.utf16.first
    }

    /// The names of the keys of each code, as DIME 2 joins them (ReverseCodeNames.h). lime-core leaves out the codes
    /// that cannot be shown.
    private func reverseCodes(_ word: String, _ method: InputMethod) -> String? {
        if method == .phonetic && !options.listsReading(of: word) { return nil }
        var source = options
        source.method = method
        let names = Keyboard(source, model: model).names
        let codes = model.words(source.table, word, reverse: true)
        guard !codes.isEmpty else { return nil }
        return codes.map { $0.map { names[$0] ?? String($0) }.joined() }.joined(separator: "|")
    }

    /// The complete code of a candidate of a converted wildcard code.
    private func wildcardCode(_ index: Int) -> String? {
        guard isWildcard else { return nil }
        let codes = options.array30
            ? arrayWords(code, codes: true)
            : typedWords(options.table, code, codes: true)
        return codes.indices.contains(index) ? codes[index] : nil
    }

    /// 聯想預選 also learns the selection from a list.
    private func selectionRecord(_ index: Int, in words: [String]) -> Learning? {
        guard options.selection == .preselect, words.indices.contains(index), words.count > 1, !code.contains(where: { "*?".contains($0) }),
              let buffer = SmartBuffer(model: model, phonetic: options.method == .phonetic, before: context),
              buffer.insert(key: options.keyPrefix + code, words: words, picked: UInt32(index))
        else { return nil }
        return buffer.learning()
    }

    /// `automatic`: 打滿四碼自動上字. With no sentence yet it sends the word and starts none (KeyHandler.cpp:935-938).
    private func convert(_ client: TextClient, symbols: Bool = false, automatic: Bool = false) {
        let method = options.method
        let symbolTable = symbols && method == .phonetic
        var results: [String] = []
        // 倚天鍵盤 has its own symbols under the key followed by "e" (PhoneticPunctuation.h, collect).
        if symbolTable && options.phoneticKeyboard == .eten { results = model.words("phonetic_symbol", code + "e") }
        if results.isEmpty {
            results = options.array30 ? arrayWords(code)
                : symbolTable ? model.words("phonetic_symbol", code) : typedWords(options.table, code)
        }
        guard !results.isEmpty else {
            // DIME 2 says so if 字集查詢範圍 hides all words of the code (DIME.cpp, DoBeep).
            let hidden = !symbolTable && !isWildcard && (options.array30
                ? options.arrayScope == .big5 && !model.array(code).isEmpty
                : options.charsetFilter != nil && !model.words(options.table, code).isEmpty)
            if hidden { error("此碼的字不在字集查詢範圍內", seconds: 2) }
            // A bad 注音 code is a warning.
            else if method == .phonetic { warn() } else { error() }
            // DIME 2 never clears a 注音 code (KeyHandler.cpp:985-991).
            if method == .phonetic ? symbols : options.clearOnError { code = "" }
            show()
            return
        }
        let literal = symbols || (options.array30 && code.hasSuffix("'")) || code.contains(where: { "*?".contains($0) })
        let direct = automatic && smart == nil
        if options.smart && !literal && !direct && !(specialOnly && smart == nil) {
            append(results, key: options.keyPrefix + code, client: client)
        } else if results.count == 1 {
            if direct {
                _ = showCodes(results[0])
                commit(results[0], client, pick: Learning.Pick(before: context, word: results[0]))
                skipSpace = options.fourCodes
            } else {
                selectLiteral(results[0], client, wildcard: wildcardCode(0))
            }
        } else {
            show(results, as: .converted, at: literal ? 0 : preselect(results))
            addEmoji(literal ? nil : results[0])
        }
        // 候選字提示音 (KeyHandler.cpp:997-999).
        if results.count > 1 && method == .dayi && options.candidateSound { beep?() }
    }

    /// DIME 2 highlights the candidate that comes first in the next words after the preceding text, and
    /// otherwise the first candidate (KeyHandler.cpp:827, CompositionProcessorEngine.cpp:675).
    private func preselect(_ candidates: [String]) -> Int {
        guard options.selection == .preselect, !context.isEmpty else { return 0 }
        let first = candidates.prefix(keyboard.keys.count)
        let last = context.hasSuffix(lastCommit) ? lastCommit.unicodeScalars.count : 0
        for word in NextWords.words(model, context, last: last, limit: 1000) {
            if let index = first.firstIndex(of: word.text) { return index }
        }
        return 0
    }

    private func preview() {
        guard !code.isEmpty else { show(); return }
        let wildcard = code.contains(where: { "*?".contains($0) })
        if options.array30 {
            // 行列30 always lists while the user types (SetupCompositionProcesseorEngine.cpp:75-76).
            // The 簡碼 list of one or two keys has its own table, which no scope filters.
            show(code.count > 2 || wildcard ? arrayWords(code, mode: LimeDeskArrayPreview)
                : model.array(code, mode: LimeDeskArrayPreview, extensions: options.arrayExtensions))
        } else if options.live {
            let same = wildcard ? [] : typedWords(options.table, code)
            let longer = typedWords(options.table, wildcard ? code : code + "*")
            let results = same + longer.filter { !same.contains($0) }
            // DIME 2 preselects only among the words of the typed code, and not for 注音 (KeyHandler.cpp:420-432).
            let index = options.method != .phonetic && same.count > 1 ? preselect(Array(same.prefix(keyboard.keys.count))) : 0
            show(results, at: index)
            exact = same
            addEmoji(wildcard ? nil : same.first)
        } else {
            show()
        }
    }

    private func select(_ index: Int, _ client: TextClient) {
        guard page?.enabled(index) == true else {
            if options.method == .phonetic { warn() } else { error() }
            // DIME 2 also clears the code at an empty place of the 簡碼 list (CandidateHandler.cpp:596-601).
            if list == .preview && options.clearOnError && words.indices.contains(index) { code = ""; show() }
            return
        }
        if list == .twoCode {
            selectTwoCode(index, client)
        } else if list == .correction {
            if index >= wordCount {
                if smart?.replace(emojiRange, withEmoji: words[index]) != true { error() }
            } else if smart?.choose(index) != true { error() }
            show()
        } else if index >= wordCount {
            // An emoji goes out as a word does. It has no code to show.
            let emoji = words[index]
            commit(emoji, client, pick: Learning.Pick(before: context, word: emoji), record: Learning(emoji: [emoji]))
        } else if list == .next {
            // lime-core takes no pick of the first result, which only confirms the order. It counts as a typed pair.
            let result = index > 0 && suggestions.indices.contains(index) ? suggestions[index] : nil
            let pick = Learning.Pick(before: context, word: words[index], next: result.map { ($0.before, $0.kind) })
            // DIME 2 treats a pick from the next words as any other word.
            if showCodes(words[index]) { commit(words[index], client, pick: pick) } else { warn(); show() }
        } else {
            if options.smart, list == .preview, options.array30, code.count <= 2,
               !code.contains("*"), !code.contains("?") {
                var keep = [UInt32](repeating: 0, count: words.count)
                var picked: UInt32 = 0
                let count = withTexts(words) { texts in
                    lime_session_slot(texts, texts.count, 1, index, &keep, &picked)
                }
                guard count > 0 else { error(); return }
                let candidates = keep.prefix(count).map { words[Int($0)] }
                append(candidates, key: options.keyPrefix + code, kind: .shortCode, picked: picked, client: client)
            } else {
                let record = list == .converted ? selectionRecord(index, in: Array(words.prefix(wordCount)))
                    : options.live ? selectionRecord(index, in: exact) : nil
                selectLiteral(words[index], client, record: record,
                              wildcard: list == .converted ? wildcardCode(index) : nil)
            }
        }
    }

    public func click(_ index: Int, revision token: UInt64, client: TextClient) {
        guard !client.isSecure, pending == 0 else { discard(); return }
        guard revision == token, page?.range.contains(index) == true else { return }
        syncContext(client)
        guard revision == token else { return }
        invalidate()
        select(index, client)
        refresh(client)
    }

    /// A button, the wheel or the scroll bar of the candidate window.
    public func candidateCommand(_ key: Key, revision token: UInt64, client: TextClient) {
        guard revision == token, page != nil else { return }
        // In 二碼模式 the keys ↑ and ↓ have other rules, so its buttons only move in the list.
        guard list == .next || list == .twoCode else { _ = handle(key, client: client); return }
        // These move through the next words. They do not close the list as a key does.
        guard !client.isSecure, pending == 0 else { discard(); return }
        syncContext(client)
        guard revision == token else { return }
        invalidate()
        _ = navigate(key)
        refresh(client)
    }

    /// DIME 2: a closed list takes no cursor key. An expanded list takes them, and Return or Space after a move.
    private func browse(_ key: Key, _ client: TextClient) -> Bool {
        switch key {
        case .left, .right, .up, .down:
            if browsing { return navigate(key) }
        case .home, .end, .pageUp, .pageDown:
            _ = navigate(key)
        case .enter, .space:
            guard browsing else { return false }
            select(selected, client)
            return true
        case .escape:
            return navigate(key)
        default:
            return false
        }
        browsing = true
        return true
    }

    /// The next page, and after the last one the first.
    private func turnPage() {
        let start = page?.range.upperBound ?? words.count
        selected = start < words.count ? start : 0
    }

    func navigate(_ key: Key) -> Bool {
        guard let page else { return false }
        let stride = page.keys.count
        let next: Int
        switch key {
        case .toggleCandidates where options.horizontal && words.count > stride:
            expanded.toggle()
            browsing = false
            return true
        case .down where options.horizontal && !expanded && words.count > stride:
            expanded = true
            return true
        // Without 以方向鍵換頁 a key across the list turns no page. ↓ still expands the list.
        case .left where !options.arrowPages && !options.horizontal && list != .correction,
             .right where !options.arrowPages && !options.horizontal && list != .correction,
             .up where !options.arrowPages && options.horizontal && !expanded,
             .down where !options.arrowPages && options.horizontal && !expanded:
            return true
        case .left: next = selected - (options.horizontal || list == .correction ? 1 : stride)
        case .right: next = selected + (options.horizontal || list == .correction ? 1 : stride)
        case .up: next = selected - (options.horizontal ? page.columns : 1)
        case .down: next = selected + (options.horizontal ? page.columns : 1)
        case .candidatePage(let destination):
            let size = page.columns * 5
            guard expanded, (0...((words.count - 1) / size)).contains(destination) else { return false }
            next = destination * size + selected % size
        case .pageUp: next = selected - (expanded ? page.columns * 5 : stride)
        case .pageDown: next = selected + (expanded ? page.columns * 5 : stride)
        case .home: next = page.range.lowerBound
        case .end: next = page.range.upperBound - 1
        case .escape where expanded:
            expanded = false
            browsing = false
            return true
        default: return false
        }
        selected = min(max(0, next), words.count - 1)
        return true
    }

    @discardableResult
    public func handle(_ input: Key, shifted: ShiftedKey? = nil, client: TextClient) -> Bool {
        guard !client.isSecure, pending == 0 else { discard(); return false }
        LearningQueue.shared.retry()
        syncContext(client)
        invalidate()
        defer { refresh(client) }
        // DIME 2 takes the Space that a user types after the fourth code (KeyEventSink.cpp, _SkipAutoSpace).
        let skip = skipSpace
        skipSpace = false
        if skip && input == .space && code.isEmpty {
            if list == .next { show() }
            return true
        }
        if options.twoCode ? handleTwoCode(input, client) : route(input, shifted, client) { return true }
        // 全形 widens each printable key that the composition does not take (KeyEventSink.cpp:265-279).
        guard fullWidth, let typed = printable(input, shifted) else { return false }
        return insert(FullHalfMode.widen(typed), client, learning: nil)
    }

    private func printable(_ key: Key, _ shifted: ShiftedKey?) -> String? {
        let character: Character
        switch key {
        case .character(let typed), .keypad(let typed, _): character = typed
        case .space: character = " "
        case .shiftedDigit: guard let shifted else { return nil }; character = shifted.symbol
        default: return nil
        }
        guard let scalar = character.unicodeScalars.first, (0x20...0x7E).contains(scalar.value) else { return nil }
        return String(character)
    }

    /// Shift-typing in Chinese mode with no code and no text (KeyProcesser.cpp:707-778). True: LIME sent the
    /// character of the setting. False: the key goes on as typed.
    private func shiftEnglish(_ shifted: ShiftedKey, _ client: TextClient) -> Bool {
        guard code.isEmpty, smart == nil, words.isEmpty else { return false }
        let base = shifted.base, symbol = shifted.symbol
        let output = shifted.output(options)
        // A wildcard stays a wildcard, unless the setting gives the digit of its key.
        let wildcard = symbol == "?" || (symbol == "*" && options.method != .phonetic)
        guard !wildcard || output.isNumber else { return false }
        // Chinese punctuation and a symbol that is a code key come first.
        guard shifted.capsLock || !keyboard.symbolKeys.contains(symbol), wildcard || keyboard.names[symbol] == nil else { return false }
        // Only the keys that are code keys, and the address keys of 大易, follow the setting.
        guard keyboard.names[base] != nil || (options.method == .dayi && DayiAddressKey(rawValue: base) != nil),
              output != symbol else { return false }
        commit(fullWidth ? FullHalfMode.widen(String(output)) : String(output), client, offerNext: false)
        return true
    }

    /// The keys that open or continue a code from the main keyboard even with 僅用數字鍵盤輸入字根
    /// (KeyProcesser.cpp:439-505 and 897-911).
    private func composesFromMainRow(_ key: Character) -> Bool {
        if key == "?" || (key == "*" && options.method != .phonetic) { return true }
        switch options.method {
        case .dayi: return code == "=" || (code.isEmpty && key == "=")
        case .array:
            if options.array40 {
                return (code.isEmpty && "hH8".contains(key)) || ((code == "h" || code == "8") && "'[]-=".contains(key))
            }
            return (code.isEmpty && "wW".contains(key)) || ((code == "w" || code == "hg") && key.isNumber)
                || (!code.isEmpty && key == "'")
        default: return false
        }
    }

    private func route(_ input: Key, _ shifted: ShiftedKey?, _ client: TextClient) -> Bool {
        var key = input
        var keypad = false
        if case .keypad(let character, let shift) = key {
            keypad = true
            let numbers = options.numericKeypad == .numbers
            // Outside 數字鍵盤輸入數字符號, the digit of a symbol code comes before the list.
            let symbolCode = !numbers && options.array30 && (code == "w" || code == "hg")
            if let digit = character.wholeNumberValue, let page, !symbolCode {
                // A keypad digit selects by place (BaseStructure.cpp:271-305). Space is the first 大易 key, so
                // there 0 is the first candidate. With the third value a next word needs Shift.
                let next = list == .next
                if !next || shift || options.numericKeypad != .codeKeysOnlyWhileComposing {
                    let slot = !next && options.method == .dayi ? digit : (digit + 9) % 10
                    if slot < page.shortcutCount { select(page.shortcutStart + slot, client) }
                    return true
                }
            }
            if numbers {
                if list == .converted { select(selected, client) }
                // DIME 2 takes the key while a code is open (KeyProcesser.cpp:1024-1034).
                else if !code.isEmpty { return true }
                return leave(client)
            }
            if options.method == .dayi, character == "-", list != .converted, list != .correction {
                key = .dayiAddress(.minus)
            } else {
                key = .character(character)
            }
        }
        if case .dayiAddress(let address) = key {
            guard options.method == .dayi else { return false }
            // An open list takes the key as its selector. Otherwise the key is output, after the sentence.
            // So does the list that follows the typing, for its own selectors.
            let selects = options.live && !words.isEmpty && keyboard.keys.contains(address.rawValue)
            if list == .converted || list == .correction || selects {
                guard keyboard.keys.contains(address.rawValue) else { return false }
                key = .character(address.rawValue)
            } else {
                let suffix = address.output(symbols: options.dayi.addressSymbols)
                commit((smart?.text ?? "") + suffix, client, offerNext: false, learning: smart?.learning())
                return true
            }
        }
        if options.numericKeypad == .codeKeysOnlyWhileComposing, !keypad, case .character(let typed) = key,
           !(list != .next && page?.keys.contains(typed) == true), !composesFromMainRow(typed) {
            if list == .converted { select(selected, client) }
            else if !code.isEmpty { return true }
            if list == .next { show() }
            if let shifted, shiftEnglish(shifted, client) { return true }
            return leave(client)
        }
        if list == .next {
            if case .shiftedDigit(let digit) = key, let page, let place = page.keys.firstIndex(of: digit) {
                if place < page.shortcutCount { select(page.shortcutStart + place, client) }
                return true
            }
            if key == .toggleCandidates { return navigate(key) }
            if expanded, browse(key, client) { return true }
            show()
            // DIME 2 takes Escape to close the list.
            if key == .escape { return true }
        }
        if navigate(key) { return true }
        if list == .correction || list == .converted {
            switch key {
            case .escape, .backspace, .delete: code = ""; show(); return true
            case .enter: select(selected, client); return true
            case .space:
                // DIME 2 turns the page only if there is another one (KeyProcesser.cpp:643-658).
                // DIME 2 pages each candidate list that it shows while 以空白鍵換頁 is on, the 智慧選字
                // correction list too (KeyProcesser.cpp:643-647). Otherwise Space takes the highlighted word.
                // Only the words count, not the emoji after them.
                if options.spacePages && wordCount > keyboard.keys.count {
                    turnPage()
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
        if let shifted, !keypad, case .character = key, shiftEnglish(shifted, client) { return true }
        switch key {
        case .escape where active, .delete where !code.isEmpty:
            if active { clear(); return true }
        case .backspace where !code.isEmpty:
            code.removeLast()
            preview()
            return true
        // DIME 2 also pages the 行列40 and the wildcard preview (KeyProcesser.cpp:852-868).
        case .space where list == .preview && !code.isEmpty && options.spacePages && wordCount > keyboard.keys.count
                && (options.array40 || options.live || code.contains(where: { "*?".contains($0) })):
            turnPage()
            return true
        // In the list that follows the typing, Space and Return take the highlighted word (KeyProcesser.cpp:830-866).
        case .enter where options.live && !words.isEmpty, .space where options.live && !words.isEmpty:
            select(selected, client)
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
                if !smart.targetIsMark && words.indices.contains(selected) {
                    emojiRange = smart.range(ofCandidate: selected)
                    addEmoji(words[selected])
                }
                return true
            default: break
            }
        }
        if let smart { commit(smart.text, client, offerNext: false, learning: smart.learning()) }
        clear()
        // The application gets this key, so its caret and text change.
        context = ""
        client.forgetCaret()
        return false
    }

    private func character(_ typed: Character, _ client: TextClient) -> Bool {
        var key = typed
        let method = options.method
        // With Caps Lock DIME 2 has no symbol keys (KeyProcesser.cpp, IsVirtualKeyKeystrokeComposition).
        if method == .phonetic, code.isEmpty, !capsLock, keyboard.symbolKeys.contains(key) {
            code = String(key)
            convert(client, symbols: true)
            return true
        }
        // In 注音 the digits stay zhuyin keys. DIME 2 gives them to its list, so no digit or tone could be typed.
        if method == .array || (options.live && method != .phonetic), !code.isEmpty {
            let array30Symbol = options.array30 && key.isNumber && (code == "w" || code == "hg")
            let array40Symbol = options.array40 && "'[]-=".contains(key) && (code == "h" || code == "8")
            if array30Symbol || array40Symbol {
                code.append(key)
                convert(client, symbols: true)
                return true
            }
            if let slot = keyboard.keys.firstIndex(of: key), let page {
                if method == .array { select(page.start + slot, client) }
                else if slot < page.shortcutCount { select(page.shortcutStart + slot, client) }
                return true
            }
            // With 打滿四碼自動上字 DIME 2 has no ' key.
            if options.array30, !options.fourCodes, key == "'" {
                code.append(key)
                convert(client)
                return true
            }
        }
        if method == .phonetic && options.phoneticKeyboard == .eten {
            guard let standard = PhoneticKeyboard.etenKeys[key] else { return !code.isEmpty }
            key = standard
        }
        // 結束鍵 of LIME: a code key joins the code and ends it. Another one ends the code and is then typed as itself.
        if keyboard.commitKeys.contains(key) {
            let joins = keyboard.names[key] != nil
            if joins { code.append(key) }
            if !code.isEmpty {
                convert(client)
                if list == .converted { select(selected, client) }
                if joins { return true }
            }
        }
        let wildcard = key == "?" || (method != .phonetic && key == "*")
        if wildcard && code.isEmpty { return false }
        guard wildcard || keyboard.names[key] != nil else { return !code.isEmpty }
        if method == .phonetic {
            let newCode = keyboard.syllable(code, adding: key)
            guard !newCode.isEmpty, newCode.count <= 4 else { warn(); return true }
            code = newCode
            if keyboard.endKeys.contains(key) { convert(client) } else { preview() }
        } else {
            // A 大易 code after "=" has no such limit, as in DIME 2 (KeyProcesser.cpp:89).
            guard code.count < options.codeLimit || (method == .dayi && code.first == "=") else {
                error()
                if options.clearOnError { code = ""; show() }
                return true
            }
            code.append(key)
            // 打滿四碼自動上字. The symbol codes of 行列40 start with h or 8.
            if (options.fourCodes && code.count == 4 && !(options.array40 && "h8".contains(code.prefix(1)))
                || method == .array10 && options.autoCommit > 0 && code.count >= options.autoCommit)
                && !code.contains(where: { "*?".contains($0) }) {
                convert(client, automatic: true)
            } else {
                preview()
            }
        }
        return true
    }
}
