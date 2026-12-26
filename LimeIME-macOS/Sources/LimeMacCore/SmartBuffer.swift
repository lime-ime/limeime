import Foundation
import CLime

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
    var records: [Record]
    var wordCount: Int
    var generation: Int32

    func write(to model: Model) -> Bool {
        guard !model.readOnly, !records.isEmpty else { return false }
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

    init?(model: Model, phonetic: Bool, before: String) {
        guard let graph = lime_graph_new() else { return nil }
        self.graph = graph
        self.model = model
        self.before = model.readOnly ? "" : before
        source.model = model.handle
        state.phonetic = phonetic ? 1 : 0
        state.anchor = -1
    }

    deinit { lime_graph_free(graph) }

    var text: String { units.map(\.value).joined() }
    var firstSelection: Int { Int(units.first?.cell.selected ?? 0) }
    var count: Int { units.count }
    var caret: Int { edit(LimeDeskOperationCaret) }
    var cursor: Int { state.cursor }
    var activeRange: NSRange? {
        let target = edit(LimeDeskOperationTarget)
        guard units.indices.contains(target) else { return nil }
        let start = units.prefix(target).reduce(0) { $0 + $1.value.utf16.count }
        return NSRange(location: start, length: units[target].value.utf16.count)
    }

    private func withBuffer<T>(count: Int? = nil, _ body: (LimeDeskBuffer) -> T) -> T {
        let part = units.prefix(count ?? units.count)
        let strings = [before] + part.flatMap { [$0.key] + $0.words }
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
                                         punctuation: unit.kind == .literal ? 1 : 0,
                                         kind: unit.kind.rawValue | (cell.boundary * 4) | (cell.end * 16))
                }
                return inputs.withUnsafeBufferPointer {
                    body(LimeDeskBuffer(data: $0.baseAddress, count: $0.count, before: views[0],
                                        cursor: min(state.cursor, max(0, part.count - 1)),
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

    func insert(key: String, words: [String], kind: Kind = .normal, picked: UInt32? = nil) -> Bool {
        guard !words.isEmpty, count <= LimeDeskMaximumUnits else { return false }
        var unit = Unit(key: key, words: words, kind: kind)
        if let picked {
            unit.cell.selected = picked
            unit.cell.initial = picked
            unit.cell.locked = 1
            unit.cell.span = 1
        }
        return change(LimeDeskOperationInsert) { units.insert(unit, at: $0) }
    }

    func release(_ accept: (String, Learning?) -> Bool) {
        let original = (units, state, menu)
        let count = edit(LimeDeskOperationRelease, lime_graph_first(graph))
        guard count > 0, count < units.count else { return }
        let remaining = state
        let text = units.prefix(count).map(\.value).joined()
        let record = learning(count: count)
        (units, state, menu) = original
        guard accept(text, record) else { return }
        units.removeFirst(count)
        state = remaining
        menu.removeAll()
        if !model.readOnly { before = String((before + text).suffix(64)) }
    }

    func erase(forward: Bool) -> Bool {
        change(forward ? LimeDeskOperationEraseNext : LimeDeskOperationErase) { units.remove(at: $0) }
    }

    func move(_ direction: Int) { edit(LimeDeskOperationMove, direction) }

    func openMenu() -> Int {
        var items: [Item] = []
        let result = withBuffer { buffer in
            withUnsafeMutablePointer(to: &items) { output in
                lime_graph_menu(source, buffer, output, { context, text, start, indices, count, _ in
                    let list = context!.assumingMemoryBound(to: [Item].self)
                    list.pointee.append(Item(text: text.string, start: start,
                                             indices: Array(UnsafeBufferPointer(start: indices, count: count))))
                    return 1
                })
            }
        }
        menu = result == 1 ? items : []
        return edit(LimeDeskOperationHighlight)
    }

    func choose(_ index: Int) -> Bool {
        guard menu.indices.contains(index) else { return false }
        return change(LimeDeskOperationChoose, argument: index) { _ in }
    }

    func learning(count: Int? = nil) -> Learning? {
        guard !model.readOnly, let generation else { return nil }
        var records: [Learning.Record] = []
        var wordCount = 0
        for kind in 0...1 {
            let result = withBuffer(count: count) { buffer in
                withUnsafeMutablePointer(to: &records) { output in
                    lime_graph_learning(graph, buffer, Int32(kind), output, { context, key, word in
                        context!.assumingMemoryBound(to: [Learning.Record].self).pointee.append((key.string, word.string))
                        return 1
                    })
                }
            }
            guard result == 1 else { return nil }
            if kind == 0 { wordCount = records.count }
        }
        return records.isEmpty ? nil : Learning(records: records, wordCount: wordCount, generation: generation)
    }
}
