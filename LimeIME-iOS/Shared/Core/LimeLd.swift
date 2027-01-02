/*
 *
 *  *
 *  **    Copyright 2026, The LimeIME Open Source Project
 *  **
 *  **    Project Url: http://github.com/lime-ime/limeime/
 *  **
 *  **    This program is free software: you can redistribute it and/or modify
 *  **    it under the terms of the GNU General Public License as published by
 *  **    the Free Software Foundation, either version 3 of the License, or
 *  **    (at your option) any later version.
 *  *
 *  **    This program is distributed in the hope that it will be useful,
 *  **    but WITHOUT ANY WARRANTY; without even the implied warranty of
 *  **    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 *  **    GNU General Public License for more details.
 *  *
 *  **    You should have received a copy of the GNU General Public License
 *  **    along with this program.  If not, see <http://www.gnu.org/licenses/>.
 *  *
 *
 */

import Foundation
import LimeCoreC

/// One session of the 連打 search of lime-core, for one table. The rules are in native/lime-core/include/lime_ld.h.
///
/// The session knows the typed keys and the picks of the present input, so lime-core can learn its phrases. `type`, `end`, `pick`,
/// `confirm` and `finish` never wait for a search. Call them in the order of the user.
///
/// It reads the table, the model and the learning in `lime.db` itself, with its own connection. LimeLd.java is the same for Android.
final class LimeLd {
    /// `plain`: the keys are the keys of the table.
    enum Keyboard: Int32 {
        case standard = 0, eten = 1, symbols = 2, plain = 3, hsu = 4, eten26 = 5
    }

    /// One result. A pick takes the first `keys` typed keys. `sources` is a sum of `LIME_LD_TABLE` and so on, `flags` one of
    /// `LIME_LD_USED` and so on.
    struct Found: Equatable {
        let text: String
        let keys: Int, sources: Int, flags: Int
        /// The number of keys of each character, or empty if lime-core does not know them
        let cuts: [Int]
        /// The code of the row for an unfinished code of a table without tones, else the picked keys, as keys of the table with their tones
        let code: String
        /// For `pick`
        fileprivate var session: UUID?, revision: UInt64 = 0, place: Int

        fileprivate init(text: String, keys: Int, sources: Int, flags: Int, cuts: [Int], code: String, session: UUID? = nil, revision: UInt64 = 0, place: Int) {
            (self.text, self.keys, self.sources, self.flags, self.cuts, self.code) = (text, keys, sources, flags, cuts, code)
            (self.session, self.revision, self.place) = (session, revision, place)
        }

        /// The same result, for a pick that takes another number of the typed keys
        func taking(_ typedKeys: Int) -> Found {
            Found(text: text, keys: typedKeys, sources: sources, flags: flags, cuts: cuts, code: code, session: session, revision: revision, place: place)
        }

        /// A result without a session, whose code is the keys that a pick takes
        init(_testText text: String, code: String) {
            self.init(text: text, keys: code.count, sources: 0, flags: 0, cuts: [], code: code, place: 0)
        }
    }

    static let unfinished = Int(LIME_LD_UNFINISHED), shortCode = Int(LIME_LD_SHORT_CODE)
    /// Only for a joined phrase in a table without tones: lime-core does not know the step from one of its words to the next.
    static let loose = Int(LIME_LD_LOOSE)
    static let table = Int(LIME_LD_TABLE), built = Int(LIME_LD_BUILT), learned = Int(LIME_LD_LEARNED)
    /// The phrases that come with LIME
    static let supplied = Int(LIME_LD_TABLE) | Int(LIME_LD_MODEL)

    /// The state of 快拼. `noIndex`: the model has no usable index, and 連打 works as without 快拼.
    enum Quick: Int32 {
        case off = 0, ready = 1, noIndex = 2
    }

    /// `code` is one of `LIME_...`. For example after `LIME_BUSY`, `LIME_CANCELLED` and `LIME_OUTDATED`, use the present search.
    struct Failure: Error {
        let code: Int, sqlite: Int

        init(_ result: LimeResult) {
            code = Int(result.code)
            sqlite = Int(result.sqlite)
        }
    }

    /// The same for the whole session
    private(set) var quick = Quick.off
    /// For all that can last. `lock` is only for the handle, so nobody waits for a search there.
    private let work = NSLock(), lock = NSLock()
    private var handle: OpaquePointer?
    private let id = UUID()
    /// `lime_ld_results` can go on after the list is there, and nobody waits for that.
    private let searches = DispatchQueue(label: "org.limeime.ld-results", qos: .userInteractive)
    /// All of this only with `lock`: the keys that lime-core has
    private var typed: [UInt8] = []
    /// lime-core refused a key, so it has other keys than the user typed.
    private var isWrong = false
    /// A pick waits for `confirm`, or the memory of the last input goes away. Then lime-core takes no key, and it waits here.
    private var isHeld = false
    /// The number of keys of the pick that waits
    private var picked = 0
    private var later: [UInt8]?
    private var endsFirst = false

    /// - Parameters:
    ///   - database: the live `lime.db`, with the tables, the language model and the learning
    ///   - table: a name that lime-core knows
    ///   - build: also joins words to new phrases (智慧組詞)
    ///   - quick: also 快拼, if the model has the index for it
    ///   - sort: what the user picks often comes first
    ///   - near: also the unfinished codes of a table without tones
    init(database: URL, table: String, keyboard: Keyboard, build: Bool, quick: Bool, sort: Bool, near: Bool) throws {
        let result = Self.withText(database.path) { database in
            Self.withText(table) { table in
                var options = LimeLdTable(database: database, table: table, keyboard: keyboard.rawValue, build: build ? 1 : 0,
                                          quick: quick ? 1 : 0, sort: sort ? 1 : 0, near_codes: near ? 1 : 0)
                let result = lime_ld_open_table(&options, &handle)
                // Without 智慧組詞, the list has only rows of the table. With `sort`, the picks of the user move them.
                guard result.code == LIME_OK, !build else { return result }
                return lime_ld_rows_only(handle, 1)
            }
        }
        guard result.code == LIME_OK else { throw Failure(result) }
        var state: Int32 = 0
        if lime_ld_quick(handle, &state).code == LIME_OK { self.quick = Quick(rawValue: state) ?? .off }
    }

    deinit { close() }

    /// The present keys: all that the user typed and did not pick yet. The session compares them with those that it has.
    func type(_ keys: String) {
        lock.withLock {
            guard handle != nil else { return }
            if isHeld { later = Array(keys.utf8) } else { change(Array(keys.utf8)) }
        }
    }

    /// The input ended. Two or more picks of it are a phrase, also if keys are left.
    func end() {
        lock.withLock {
            guard handle != nil else { return }
            guard isHeld else { return change([]) }
            endsFirst = true
            later = nil
        }
    }

    /// Backspace on the last key also ends the open phrase in lime-core.
    private func change(_ keys: [UInt8]) {
        let same = zip(typed, keys).prefix { $0 == $1 }.count
        var isDone = true
        for _ in same..<typed.count where isDone { isDone = lime_ld_backspace(handle, nil).code == LIME_OK }
        typed = Array(keys.prefix(same))
        if isDone, same < keys.count {
            isDone = Self.withText(String(decoding: keys.dropFirst(same), as: UTF8.self)) { lime_ld_key(handle, $0, nil) }.code == LIME_OK
        }
        isWrong = !isDone
        if isDone { typed = keys }
    }

    private func goOn() {
        isHeld = false
        if endsFirst { change([]) }
        if let later { change(later) }
        endsFirst = false
        later = nil
    }

    /// Searches for the keys of `type`. `pick` needs this list. `LIME_OUTDATED`: the user typed during the search, or the table changed.
    /// - Parameter most: the number of results, or 0 for all. A longer list for the same keys starts with the shorter one.
    func results(most: Int) throws -> [Found]? {
        let answer = Answer()
        searches.async { [self] in answer.give(Result { try search(most: most, answer) }) }
        guard let (list, revision) = try answer.wait() else { return nil }
        return list.map {
            var found = $0
            found.session = id
            found.revision = revision
            return found
        }
    }

    /// The callback gives the list. What this returns only counts without a list.
    private func search(most: Int, _ answer: Answer) throws -> ([Found], UInt64)? {
        work.lock()
        defer { work.unlock() }
        let (present, isWrong) = lock.withLock { (handle, self.isWrong) }
        guard let present else { return nil }
        guard !isWrong else { throw Failure(LimeResult(code: Int32(LIME_ARGUMENT), sqlite: 0)) }
        _ = lime_ld_limit(present, Int32(clamping: most))
        let result = lime_ld_results(present, { context, results, count in
            // lime-core writes the revision before it calls this.
            let answer = Unmanaged<Answer>.fromOpaque(context!).takeUnretainedValue()
            answer.give(.success((LimeLd.found(results, count), answer.revision.pointee)))
        }, Unmanaged.passUnretained(answer).toOpaque(), answer.revision)
        guard result.code == LIME_OK else { throw Failure(result) }
        return nil
    }

    /// The first answer counts.
    private final class Answer: @unchecked Sendable {
        let revision = UnsafeMutablePointer<UInt64>.allocate(capacity: 1)
        private let lock = NSLock(), ready = DispatchSemaphore(value: 0)
        private var first: Result<([Found], UInt64)?, Error>?

        init() { revision.initialize(to: 0) }

        deinit { revision.deallocate() }

        func give(_ answer: Result<([Found], UInt64)?, Error>) {
            lock.withLock {
                guard first == nil else { return }
                first = answer
                ready.signal()
            }
        }

        func wait() throws -> ([Found], UInt64)? {
            ready.wait()
            return try lock.withLock { first! }.get()
        }
    }

    /// After a change in lime.db. lime-core reads now what changed, so the next key does not wait for it. If the user types already, that
    /// search does it. `cancel` stops this too.
    func prepare() {
        work.lock()
        defer { work.unlock() }
        guard let handle = lock.withLock({ isHeld || !typed.isEmpty ? nil : self.handle }) else { return }
        _ = Self.withText("") { lime_ld_search(handle, $0, { _, _, _ in }, nil) }
    }

    /// Before the text goes into the application. Nothing changes before `confirm`, which must follow in every case.
    /// - Parameter found: from `results`
    /// - Returns: the number for `confirm`, or nil if this list is not the present one any more
    func pick(_ found: Found) -> UInt64? {
        lock.withLock {
            var edit = LimeLdEdit()
            guard let handle, !isHeld, found.session == id,
                  lime_ld_pick(handle, found.revision, found.place, &edit).code == LIME_OK else { return nil }
            isHeld = true
            picked = Int(edit.keys)
            return edit.action
        }
    }

    /// - Parameter applied: false if the text is not in the application. Then its keys stay.
    func confirm(_ action: UInt64, applied: Bool) {
        lock.withLock {
            guard let handle, isHeld else { return }
            isWrong = lime_ld_confirm(handle, action, applied ? 1 : 0, nil).code != LIME_OK
            if applied, !isWrong { typed.removeFirst(min(picked, typed.count)) }
            goOn()
        }
    }

    /// The phrases that ended, or nil if there are none to take.
    /// - Parameter off: the switches of the user that are off
    func finish(_ off: LimeLearn.Off) -> LimeLearn? {
        lock.withLock {
            guard let handle else { return nil }
            var batch: OpaquePointer?
            var dropped = 0
            let result = lime_ld_finish(handle, off.rawValue, &batch, &dropped)
            if dropped > 0 { NSLog("LimeLd: %ld phrases were lost", dropped) }
            guard result.code == LIME_OK, let batch else {
                NSLog("LimeLd: no phrases: %d", result.code)
                return nil
            }
            return LimeLearn(batch)
        }
    }

    /// A search that knows nothing of `type`. Never use both in one session.
    /// - Parameter keys: all keys that the user typed and did not pick yet
    /// - Returns: the complete list, or nil after `close`
    func search(_ keys: String) throws -> [Found]? {
        work.lock()
        defer { work.unlock() }
        guard let handle = lock.withLock({ self.handle }) else { return nil }
        let list = List()
        let result = Self.withText(keys) { lime_ld_search(handle, $0, Self.onVisit, Unmanaged.passUnretained(list).toOpaque()) }
        guard result.code == LIME_OK else { throw Failure(result) }
        return list.found
    }

    /// Stops the searches that have started. It never waits, and a later search is normal.
    func cancel() {
        lock.withLock { if let handle { _ = lime_ld_cancel(handle) } }
    }

    /// After an import or an edit. lime-core sees most changes itself, but not each one that brings a longer code. It never waits.
    func tableChanged() {
        lock.withLock { if let handle { _ = lime_ld_table_changed(handle, 1, 1) } }
    }

    /// Frees the memory of the search after `end`. It waits for a search, and does nothing if the next input is there already.
    func freeMemory() {
        work.lock()
        defer { work.unlock() }
        let free = lock.withLock { () -> OpaquePointer? in
            // lime-core would forget the keys of the next input.
            guard !isHeld, typed.isEmpty, let handle else { return nil }
            isHeld = true
            return handle
        }
        guard let free else { return }
        _ = lime_ld_end_input(free)
        lock.withLock { goOn() }
    }

    /// Afterwards, another function can use the learning file. It waits for the end of a search, which it stops. Call `end` and `finish`
    /// before it, or the phrases are lost.
    func close() {
        cancel()
        work.lock()
        defer { work.unlock() }
        let last = lock.withLock { () -> OpaquePointer? in
            defer { handle = nil }
            return handle
        }
        if let last { _ = lime_ld_close(last, nil) }
    }

    // MARK: Border to C

    private final class List {
        var found: [Found] = []
    }

    static func withText<T>(_ text: String, _ work: (LimeUtf8) -> T) -> T {
        text.withCString { work(LimeUtf8(data: $0, size: strlen($0))) }
    }

    private static func string(_ text: LimeUtf8) -> String {
        text.data.map { String(decoding: UnsafeRawBufferPointer(start: $0, count: text.size), as: UTF8.self) } ?? ""
    }

    private static let onVisit: LimeLdVisit = { context, results, count in
        Unmanaged<List>.fromOpaque(context!).takeUnretainedValue().found = found(results, count)
    }

    private static func found(_ results: UnsafePointer<LimeLdResult>?, _ count: Int) -> [Found] {
        UnsafeBufferPointer(start: results, count: count).enumerated().map {
            Found(text: string($1.text), keys: Int($1.keys), sources: Int($1.source), flags: Int($1.flags),
                  cuts: UnsafeBufferPointer(start: $1.cuts, count: $1.cut_count).map(Int.init), code: string($1.code), place: $0)
        }
    }
}
