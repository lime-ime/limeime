import Foundation
import LimeCoreC

/// One lifetime for all the UTF-16 views in a single call to the desktop ABI.
func withTexts<T>(_ strings: [String], _ body: ([LimeDeskText]) -> T) -> T {
    let units = strings.flatMap { $0.utf16 }
    return units.withUnsafeBufferPointer { storage in
        var offset = 0
        let views = strings.map { string -> LimeDeskText in
            let size = string.utf16.count
            defer { offset += size }
            return LimeDeskText(data: storage.baseAddress?.advanced(by: offset), size: size)
        }
        return body(views)
    }
}

/// The graph supplies the complete learning transaction. Its data survives
/// the document only long enough to acknowledge the edit and write it.
struct Learning {
    typealias Record = (context: String, word: String)
    /// A word that the user picked, for the next words (聯想字詞).
    struct Pick {
        var before: String
        var word: String
        /// The values of a result of the next-word list. Nil for a candidate of the input method.
        var next: (characters: Int32, kind: Int32)?
    }
    var records: [Record] = []
    /// The emoji of the sent text. Their use is counted.
    var emoji: [String] = []
    var wordCount = 0
    var generation: Int32 = -1
    var pick: Pick?

    /// The writes of this learning. Each one is done or not done, so a second try counts nothing two times.
    var parts: [Learning] {
        var result = emoji.map { Learning(emoji: [$0]) }
        if let pick { result.append(Learning(generation: generation, pick: pick)) }
        else if !records.isEmpty { result.append(Learning(records: records, wordCount: wordCount, generation: generation)) }
        return result
    }

    @discardableResult
    func write(to model: Model) -> Bool {
        let now = Int64(Date().timeIntervalSince1970)
        var counted = false
        for text in emoji { counted = text.withText { lime_model_emoji_use(model.handle, $0, now) } == 1 || counted }
        if let pick {
            return pick.before.withText { before in
                pick.word.withText { word in
                    if let next = pick.next {
                        return lime_model_next_picked(model.handle, before, next.characters, word, next.kind, generation) == 1
                    }
                    return lime_model_next_typed(model.handle, before, word, generation) == 1
                }
            }
        }
        guard !records.isEmpty else { return counted }
        return withTexts(records.flatMap { [$0.context, $0.word] }) { views in
            let pairs = records.indices.map { LimeDeskPair(context: views[2 * $0], word: views[2 * $0 + 1]) }
            return lime_model_learn(model.handle, pairs, pairs.count, wordCount, generation) == 1
        }
    }
}

final class SmartBuffer {
    enum Kind: Int32 { case normal, shortCode, literal }

    struct Item {
        let text: String
        let start: Int
        let indices: [UInt32]
    }

    private struct Unit {
        let key: String
        let words: [String]
        let kind: Kind
        var punctuation = false
        var emoji = false
        var cell = LimeDeskCell()
        var value: String { words[Int(cell.selected)] }
    }

    private let model: Model
    private var graph: OpaquePointer
    private var source = LimeDeskSource()
    private var state = LimeDeskEditState()
    private var units: [Unit] = []
    private var generation: Int32?
    private var before: String
    private(set) var menu: [Item] = []
    /// The units are two-key codes of 大易, and the cursor follows the rules of this mode.
    private let twoKey: Bool

    init?(model: Model, phonetic: Bool, before: String, twoKey: Bool = false) {
        guard let graph = lime_graph_new() else { return nil }
        self.graph = graph
        self.model = model
        self.before = before
        self.twoKey = twoKey
        source.model = model.handle
        state.front = twoKey ? 1 : 0
        state.phonetic = phonetic ? 1 : 0
        state.anchor = -1
    }

    deinit { lime_graph_free(graph) }

    var text: String { units.map(\.value).joined() }
    var firstSelection: Int { Int(units.first?.cell.selected ?? 0) }
    var count: Int { units.count }
    var caret: Int { edit(LimeDeskOperationCaret) }
    var cursor: Int { state.cursor }
    /// The unit of the candidate list.
    var target: Int { edit(LimeDeskOperationTarget) }
    /// A mark has no candidate list.
    var targetIsMark: Bool { units.indices.contains(target) && units[target].punctuation }
    var targetWords: [String] { units.indices.contains(target) ? units[target].words : [] }
    var activeRange: NSRange? {
        let target = self.target
        guard units.indices.contains(target) else { return nil }
        let start = units.prefix(target).reduce(0) { $0 + $1.value.utf16.count }
        return NSRange(location: start, length: units[target].value.utf16.count)
    }

    private func withBuffer<T>(count: Int? = nil, _ body: (LimeDeskBuffer) -> T) -> T {
        let part = units.prefix(count ?? units.count)
        let strings = [before] + part.flatMap { [$0.key] + $0.words }
        let cursor = twoKey ? target : state.cursor
        return withTexts(strings) { texts in
            texts.withUnsafeBufferPointer { views in
                var offset = 1
                let inputs = part.map { unit -> LimeDeskInput in
                    defer { offset += 1 + unit.words.count }
                    let cell = unit.cell
                    return LimeDeskInput(words: views.baseAddress! + offset + 1, count: unit.words.count,
                                         scores: nil, scoreCount: 0, key: views[offset],
                                         value: views[offset + 1 + Int(cell.selected)], span: cell.span,
                                         selected: cell.selected, locked: cell.locked,
                                         punctuation: unit.kind == .literal || unit.punctuation ? 1 : 0,
                                         kind: unit.kind.rawValue | (cell.boundary * 4) | (twoKey ? 8 : 0) | (cell.end * 16))
                }
                return inputs.withUnsafeBufferPointer {
                    body(LimeDeskBuffer(data: $0.baseAddress, count: $0.count, before: views[0],
                                        cursor: min(cursor, max(0, part.count - 1)),
                                        phonetic: state.phonetic | 4))
                }
            }
        }
    }

    /// Use a private copy of the cell metadata. Never persist the borrowed pointers.
    @discardableResult
    private func edit(_ operation: Int, _ argument: Int = 0) -> Int {
        let indices = menu.flatMap(\.indices)
        return indices.withUnsafeBufferPointer { numbers in
            var offset = 0
            let entries = menu.map { item -> LimeDeskMenuEntry in
                defer { offset += item.indices.count }
                return LimeDeskMenuEntry(start: item.start, indices: numbers.baseAddress?.advanced(by: offset),
                                         count: item.indices.count)
            }
            return withTexts(units.flatMap { [$0.key, $0.value] }) { texts in
                var cells = units.indices.map { i -> LimeDeskCell in
                    var cell = units[i].cell
                    cell.key = texts[2 * i]
                    cell.value = texts[2 * i + 1]
                    cell.count = units[i].words.count
                    return cell
                }
                var nextState = state
                nextState.clearMenu = 0
                let result = entries.withUnsafeBufferPointer { list in
                    cells.withUnsafeMutableBufferPointer { data in
                        var request = LimeDeskRequest(state: nextState, cells: data.baseAddress, count: data.count,
                                                      menu: list.baseAddress, menuCount: list.count)
                        let result = lime_session_edit(&request, UInt32(operation), argument)
                        nextState = request.state
                        return result
                    }
                }
                guard result != -1 else { return -1 }
                state = nextState
                for i in cells.indices {
                    cells[i].key = LimeDeskText()
                    cells[i].value = LimeDeskText()
                    units[i].cell = cells[i]
                }
                if state.clearMenu != 0 { menu.removeAll() }
                return result
            }
        }
    }

    private func recalculate() -> Bool {
        // Only an append can extend the old graph. Insertion, removal
        // and correction invalidate its cached layers.
        if state.resetGraph != 0 {
            guard let fresh = lime_graph_new() else { return false }
            lime_graph_free(graph)
            graph = fresh
            state.resetGraph = 0
        }
        guard !units.isEmpty else { return true }
        var graphState = LimeDeskState()
        guard withBuffer({ lime_session_recalculate(graph, source, $0, &graphState) }) == 1 else { return false }
        let current = lime_model_generation(model.handle)
        if let generation, current != generation { return false }
        generation = current
        var choices = units
        let applied = withUnsafeMutablePointer(to: &choices) { output in
            lime_graph_apply(graph, output, { context, index, selected, end in
                let list = context!.assumingMemoryBound(to: [Unit].self)
                guard list.pointee.indices.contains(index) else { return }
                if list.pointee[index].cell.locked == 0,
                   list.pointee[index].words.indices.contains(Int(selected)) {
                    list.pointee[index].cell.selected = selected
                }
                list.pointee[index].cell.end = end
            })
        }
        guard applied == 1 else { return false }
        units = choices
        return true
    }

    private func change(_ operation: Int, argument: Int = 0, update: (Int) -> Void) -> Bool {
        let previous = (units, state, menu)
        let index = edit(operation, argument)
        guard index != -1 else { return false }
        update(index)
        guard recalculate() else {
            (units, state, menu) = previous
            state.resetGraph = 1
            _ = recalculate()
            return false
        }
        return true
    }

    func insert(key: String, words: [String], kind: Kind = .normal, picked: UInt32? = nil, punctuation: Bool = false) -> Bool {
        guard !words.isEmpty, count <= LimeDeskMaximumUnits else { return false }
        var unit = Unit(key: key, words: words, kind: kind, punctuation: punctuation)
        if let picked {
            unit.cell.selected = picked
            unit.cell.initial = picked
            unit.cell.locked = 1
            unit.cell.span = 1
        }
        return change(LimeDeskOperationInsert) { units.insert(unit, at: $0) }
    }

    /// An emoji takes the place of a word of the list. It is a mark: no word is learned with it.
    func replace(_ range: Range<Int>, withEmoji emoji: String) -> Bool {
        guard range.lowerBound >= 0, range.upperBound <= units.count, !range.isEmpty else { return false }
        var unit = Unit(key: "", words: [emoji], kind: .literal, punctuation: true, emoji: true)
        unit.cell.locked = 1
        unit.cell.span = 1
        let previous = (units, state, menu)
        // The insertion point stays. It moves behind the emoji if it was in the word.
        var place = state.cursor &+ 1
        if place > range.lowerBound {
            place = place >= range.upperBound ? place - range.count + 1 : range.lowerBound + 1
        }
        units.replaceSubrange(range, with: [unit])
        state.cursor = place &- 1
        state.anchor = -1
        state.resetGraph = 1
        menu.removeAll()
        guard recalculate() else {
            (units, state, menu) = previous
            state.resetGraph = 1
            _ = recalculate()
            return false
        }
        return true
    }

    /// The units of a candidate of the list.
    func range(ofCandidate index: Int) -> Range<Int> {
        guard menu.indices.contains(index) else { return target..<target + 1 }
        return menu[index].start..<menu[index].start + menu[index].indices.count
    }

    /// False: the first phrase cannot go out alone, or the application refused it. The text stays.
    @discardableResult
    func release(_ accept: (String, Learning?) -> Bool) -> Bool {
        let original = (units, state, menu)
        let count = edit(LimeDeskOperationRelease, lime_graph_first(graph))
        guard count > 0, count < units.count else { return false }
        let remaining = state
        let text = units.prefix(count).map(\.value).joined()
        let record = learning(count: count)
        (units, state, menu) = original
        guard accept(text, record) else { return false }
        units.removeFirst(count)
        state = remaining
        menu.removeAll()
        before = String((before + text).suffix(64))
        return true
    }

    func erase(forward: Bool) -> Bool {
        change(forward ? LimeDeskOperationEraseNext : LimeDeskOperationErase) { units.remove(at: $0) }
    }

    /// False at the end of the text. 0 to 3 are Home, End, ← and →.
    @discardableResult
    func move(_ direction: Int) -> Bool {
        menu.removeAll()
        return edit(LimeDeskOperationMove, direction) != -1
    }

    /// Set or remove the phrase boundary of the user before the cursor.
    func boundary() -> Bool { change(LimeDeskOperationBoundary) { _ in } }

    func openMenu() -> Int {
        var items: [Item] = []
        let result = withBuffer { buffer in
            withUnsafeMutablePointer(to: &items) { output -> Int32 in
                let add: @convention(c) (UnsafeMutableRawPointer?, LimeDeskText, Int, UnsafePointer<UInt32>?, Int, Double) -> Int32 = {
                    context, text, start, indices, count, _ in
                    let list = context!.assumingMemoryBound(to: [Item].self)
                    list.pointee.append(Item(text: text.string, start: start,
                                             indices: Array(UnsafeBufferPointer(start: indices, count: count))))
                    return 1
                }
                // The list of 二碼模式 comes from the graph that made the text, if that graph shows all choices.
                if twoKey && lime_graph_current_menu(graph, buffer, output, add) == 1 { return Int32(1) }
                output.pointee.removeAll()
                return lime_graph_menu(source, buffer, output, add)
            }
        }
        menu = result == 1 ? items : []
        return edit(LimeDeskOperationHighlight)
    }

    func choose(_ index: Int) -> Bool {
        guard menu.indices.contains(index) else { return false }
        return change(LimeDeskOperationChoose, argument: index) { _ in }
    }

    /// The records of one kind of lime_graph_learning.
    private func records(_ kind: Int32, from graph: OpaquePointer, buffer: LimeDeskBuffer,
                         into records: inout [Learning.Record]) -> Bool {
        withUnsafeMutablePointer(to: &records) { output in
            lime_graph_learning(graph, buffer, kind, output, { context, key, word in
                context!.assumingMemoryBound(to: [Learning.Record].self).pointee.append((key.string, word.string))
                return 1
            })
        } == 1
    }

    /// `sent`: the user committed the text of 二碼模式 with Return. It then also teaches the phrases without a selection.
    func learning(count: Int? = nil, sent: Bool = false) -> Learning? {
        guard let generation else { return nil }
        var result: [Learning.Record] = []
        var wordCount = 0
        for kind: Int32 in sent ? [0, 1, 3] : [0, 1] {
            guard withBuffer(count: count, { records(kind, from: graph, buffer: $0, into: &result) }) else { return nil }
            if kind == 0 { wordCount = result.count }
        }
        let emoji = units.prefix(count ?? units.count).filter(\.emoji).map(\.value)
        guard !result.isEmpty || !emoji.isEmpty else { return nil }
        return Learning(records: result, emoji: emoji, wordCount: wordCount, generation: generation)
    }

    /// Take a candidate of the list in 二碼模式. The result is what one selection teaches at once.
    /// The graph of the text before the selection shows which phrases it replaces.
    func chooseTwoKey(_ index: Int) -> (chosen: Bool, learning: Learning?) {
        guard menu.indices.contains(index), let fresh = lime_graph_new() else { return (false, nil) }
        let start = menu[index].start
        let previous = (units, state, menu)
        guard edit(LimeDeskOperationChoose, index) != -1 else {
            lime_graph_free(fresh)
            return (false, nil)
        }
        let before = graph
        graph = fresh
        state.resetGraph = 0
        defer { lime_graph_free(before) }
        guard recalculate(), let generation else {
            (units, state, menu) = previous
            state.resetGraph = 1
            _ = recalculate()
            return (false, nil)
        }
        var result: [Learning.Record] = []
        let read = withBuffer { buffer -> Bool in
            var buffer = buffer
            buffer.cursor = start
            return records(2, from: before, buffer: buffer, into: &result)
        }
        return (true, read && !result.isEmpty ? Learning(records: result, wordCount: 0, generation: generation) : nil)
    }
}
