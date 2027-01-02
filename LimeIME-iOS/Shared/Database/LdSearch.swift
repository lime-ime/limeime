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
import GRDB
import LimeCoreC

/// The search of LIME 7 for each input method: one session of lime-core. Each result can be nil,
/// and then LIME uses the present search. LdSearch.java is the same for Android. See LIME7.md.
///
/// It also brings the phrases of all tables into `ngram`. The session counts an input if each pick is from its lists. Every other
/// input, for example with 許氏, LIME counts itself, in `commit`. So each input counts one time.
final class LdSearch {
    /// 快拼 in this search. It works only if the database has the index for it too: `hasQuick`.
    static var quick = true

    #if LD_MEASURE
    /// What iOS counts for the limit of a keyboard. The log has numbers and no word or key of the user.
    private static func logMemory(_ what: String) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        NSLog("LdSearchTime %@: memory %llu KB, highest %lld KB", what, result == KERN_SUCCESS ? info.phys_footprint / 1024 : 0,
              result == KERN_SUCCESS ? info.ledger_phys_footprint_peak / 1024 : 0)
    }
    #endif

    /// Longer than each learned word needs, and too short for an import
    private static let longestWait: TimeInterval = 0.05
    /// Keep the ended input alive until another writer or first start lets it reach lime.db.
    private static let decisionTries = 3, pause: TimeInterval = 0.1
    /// Bound retry work on the queue shared by every input method.
    private static let longestRetry: TimeInterval = 2
    private static let longestDelay: TimeInterval = 60
    /// Between the tries at the end of an input. The queue is free then.
    private static let endPause: TimeInterval = 0.5

    /// What a session depends on. Another value needs another session.
    struct Options: Equatable {
        /// A name that `LimeDB.isValidTableName` accepts
        let table: String
        let keyboard: LimeLd.Keyboard
        /// The setting 智慧組詞
        let build: Bool
        /// What the user picks often comes first.
        let sort: Bool
        /// Also the longer codes and the shorter codes, in a table without tones
        let unfinished: Bool
        let quick = LdSearch.quick

    }

    private let database: ReplaceableDatabaseQueue
    private let isOnHold: () -> Bool
    /// The thread that gets the keys uses only this one.
    private let lock = NSLock()
    /// One search after the other
    private let searchTurn = NSLock()
    private var session: LimeLd?
    /// The options of the session, or of the last one that was not possible.
    private var options: Options?
    /// The session began before the end of the first start, so it does not know the index of 快拼.
    private var isEarly = false
    /// The number of the newest key. The keyboard gives it in the order of the keys, and the threads can come in another one.
    private var newest = 0
    private static let ends = DispatchQueue(label: "org.limeime.ld-end", qos: .utility)

    /// The present input. `lock` is for it too.
    private struct Input {
        var typed = "", committed = ""
        var picks = 0
        /// A pick is not from the session, so LIME counts the whole input.
        var isForeign = false
        /// No key came after the last pick.
        var isComplete = false
        /// The last pick was the first result of a list of LIME.
        var isFirst = false
    }
    private var input = Input()
    /// The texts of the inputs with several picks that went into the learning here, until the search server takes them. Only on `ends`.
    private var counted: [String] = []
    /// The switches of the user that are off, as the last input had them
    private var off: LimeLearn.Off = []

    /// What waits for the database. `lock` is for it too.
    private struct Use {
        let id = UUID()
        enum Kind {
            case phrase(isPicked: Bool), pair(first: String), pick(Pick)
        }
        let kind: Kind, text: String, off: LimeLearn.Off

        var pick: Pick? { if case .pick(let pick) = kind { return pick } else { return nil } }
        var isPhrase: Bool { if case .phrase = kind { return true } else { return false } }
    }

    /// The user took this row of an input table.
    struct Pick {
        let table: String, code: String, word: String
        /// Only between two equal rows
        let row: Int64
    }
    private var batches: [LimeLearn] = []
    private var uses: [Use] = []
    /// Only on `ends`.
    private var delay: TimeInterval = 0, isTryPlanned = false
    /// The object that has the file now. What waits here goes to it. `lock` is for this and the next two.
    private var successor: LdSearch?
    /// Other data took the place of the file, so nothing from here may go to it.
    private var isForgotten = false
    /// lime-core's number of the data of the file, as this object saw it last. A restore or a reset gives another one.
    private var generation: Int?

    /// For the words after a commit, of each table. Only with `nextLock`.
    private var next: LimeNext?
    private let nextLock = NSLock()

    /// Before lime-core can search, a pick raises the score in the table, and the first start brings it to `ngram`. It returns false if lime-core can
    /// search now.
    var raiseScore: (Pick) throws -> Bool = { _ in false }

    init(_ database: ReplaceableDatabaseQueue, isOnHold: @escaping () -> Bool) {
        self.database = database
        self.isOnHold = isOnHold
    }

    /// Not on the main thread.
    /// - Parameters:
    ///   - keys: the same as for `newSearch`
    ///   - wanted: the input method and its settings
    ///   - turn: from `newSearch`
    ///   - most: the number of results, or 0 for all
    /// - Returns: nil means that LIME uses the present search, and an empty list that nobody needs this search any more.
    func search(_ keys: String, _ wanted: Options, turn: Int, most: Int) -> [LimeLd.Found]? {
        searchTurn.lock()
        defer { searchTurn.unlock() }
        func isOld() -> Bool { lock.withLock { turn != newest } }
        guard !isOld() else { return [] }
        #if LD_MEASURE
        let start = DispatchTime.now().uptimeNanoseconds
        defer { Self.logMemory(String(format: "%ld keys, %.2f ms", keys.count, Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)) }
        #endif
        do {
            guard let session = try open(wanted) else { return nil }
            // lime-core searches the keys of the session. Without 智慧組詞, LIME can leave out a space of the typed ones.
            if !wanted.build { lock.withLock { if turn == newest { session.type(keys) } } }
            var found: [LimeLd.Found]?
            do {
                found = try session.results(most: most)
            } catch let error as LimeLd.Failure where error.code == LIME_OUTDATED && !isOld() {
                found = try session.results(most: most)
            }
            guard !isOld() else { return [] }
            return found?.isEmpty == false ? found : nil
        } catch let error as LimeLd.Failure where [LIME_CANCELLED, LIME_OUTDATED].contains(where: { $0 == error.code }) && isOld() {
            return [] // `close` cancels too, and then this can still be the newest key.
        } catch let error as LimeLd.Failure where [LIME_BUSY, LIME_CANCELLED, LIME_DATABASE_BUSY].contains(where: { $0 == error.code }) {
            return nil
        } catch {
            NSLog("LdSearch: the present search is used: %@", "\(error)")
            if Self.isDamage(error) { close() }
            return nil
        }
    }

    private static func isDamage(_ error: Error) -> Bool {
        guard let error = error as? LimeLd.Failure else { return false }
        return error.code == LIME_DAMAGED || error.code == LIME_OTHER_SCHEMA
    }

    private func newSession(_ wanted: Options) throws -> LimeLd {
        try LimeLd(database: URL(fileURLWithPath: database.path), table: wanted.table, keyboard: wanted.keyboard, build: wanted.build,
                   quick: wanted.quick, sort: wanted.sort, near: wanted.unfinished)
    }

    private func open(_ wanted: Options) throws -> LimeLd? {
        guard !isOnHold() else { return nil }
        let (known, present, wasEarly) = lock.withLock { (options, session, isEarly) }
        // After the end of the first start, a new session knows the index of 快拼.
        if known == wanted, try !wasEarly || database.readNow(within: Self.longestWait, FirstStart.isNeeded) != false { return present }
        // `close` runs only while nobody reads. So it finds each session that this makes, and none is made during its work.
        return try database.gate.useNow { () -> LimeLd? in
            close()
            guard let early = try database.readNow(within: Self.longestWait, FirstStart.isNeeded) else { return nil }
            let new = Result { try newSession(wanted) }
            if case .failure(let error as LimeLd.Failure) = new, error.code == LIME_DATABASE_BUSY { throw error } // The next key tries it again.
            if case .success(let session) = new, session.quick == .noIndex {
                NSLog("LdSearch: the model has no index for 快拼, and 連打 works without it")
            }
            #if LD_MEASURE
            if case .success(let session) = new { Self.logMemory("a new session, 快拼 \(session.quick)") }
            #endif
            lock.withLock {
                session = try? new.get()
                session?.type(input.typed)
                options = wanted // Also after an error. It stays until the database or a setting changes.
                isEarly = early
            }
            return try new.get()
        } ?? nil
    }

    /// For a new key, on the thread that gets the keys. The searches for older keys stop, also those that start later. It never
    /// waits. The result is the number for `search`.
    /// - Parameter keys: all keys that the user typed and did not pick yet
    func newSearch(_ keys: String) -> Int {
        let (turn, current) = lock.withLock { () -> (Int, LimeLd?) in
            newest += 1
            input.typed = keys
            input.isComplete = false
            session?.type(keys)
            return (newest, session)
        }
        current?.cancel()
        return turn
    }

    /// Puts a pick for typed keys into the application. On the thread that gets the keys, and it waits only for `commitText`. After it,
    /// `newSearch` has the keys that are left, or `endInput` comes.
    /// - Parameters:
    ///   - word: the text of the candidate, before a change to other characters
    ///   - found: from `search`, or nil for a candidate of the present search
    ///   - isFirst: the first result of the list
    func commit(_ word: String, _ found: LimeLd.Found?, isFirst: Bool, _ commitText: () -> Void) {
        let (current, action) = lock.withLock { () -> (LimeLd?, UInt64?) in
            // After one pick of LIME, the session cannot know the whole phrase any more.
            guard let found, !input.isForeign else { return (session, nil) }
            return (session, session?.pick(found))
        }
        commitText()
        if let action { current?.confirm(action, applied: true) }
        lock.withLock {
            input.picks += 1
            input.committed += word
            input.isComplete = true
            input.isFirst = isFirst
            // A new session in between does not know this pick.
            guard action == nil || current !== session else { return }
            input.isForeign = true
            current?.end()
        }
    }

    /// After each change of the table. It never waits.
    func tableChanged(_ change: ReplaceableDatabaseQueue.Change) {
        guard change != .none else { return }
        let current = lock.withLock { () -> LimeLd? in
            if session == nil { options = nil }
            return session
        }
        if change == .rows {
            current?.tableChanged()
            prepare()
        }
    }

    /// After each write into lime.db: lime-core reads the change before the next key comes. It never waits.
    private func prepare() {
        Self.ends.async { [weak self] in
            guard let self, !self.isOnHold() else { return }
            self.lock.withLock { self.session }?.prepare()
        }
    }

    /// The input ended, so its searches stop and its memory is free. It never waits: another thread does it. If the search for
    /// the next input comes first, the memory stays until the end of that one. The phrases of the input go into the database.
    /// - Parameter off: the switches of the user that are off
    func endInput(_ off: LimeLearn.Off) {
        let (last, current) = lock.withLock { () -> (Input, LimeLd?) in
            newest += 1
            self.off = off
            defer { input = Input() }
            session?.end()
            return (input, session)
        }
        guard !last.typed.isEmpty || last.picks > 0 else { return }
        current?.cancel()
        Self.ends.async { [self] in
            current?.freeMemory()
            #if LD_MEASURE
            Self.logMemory("after the end of the input")
            #endif
            var isCounted = false
            if last.picks > 1 || last.picks == 1 && !last.isForeign {
                let batch = current?.finish(off)
                isCounted = batch != nil && !last.isForeign
                keep(batch)
            }
            // As in lime-core: one pick counts only if it took all keys, and not for the first result, because the user only confirmed the order.
            if last.isForeign, last.picks > 1 || last.isComplete && !last.isFirst {
                keep(last.committed, isPicked: last.picks == 1, off)
                isCounted = true
            }
            if isCounted, last.picks > 1 { counted.append(last.committed) }
            write()
            prepare()
        }
    }

    /// The inputs with several picks that ended are in the learning already. LIME must not count their texts again. Not on the main thread.
    /// - Parameter taking: forget them, at the end of the text field
    func countedInputs(taking: Bool) -> [String] {
        Self.ends.sync {
            defer { if taking { counted = [] } }
            return counted
        }
    }

    /// Phrases of separate inputs, which no session knows. Not for the phrases of one input. It waits for the writing, so that the exchange
    /// with the app has them. Not on the main thread.
    /// - Parameters:
    ///   - isPicked: the user picked each one from a list of LIME. Otherwise LIME joined them.
    ///   - off: the switches of the user that are off
    func learn(_ phrases: [String], isPicked: Bool, _ off: LimeLearn.Off) {
        Self.ends.sync {
            for phrase in phrases { keep(phrase, isPicked: isPicked, off) }
            write()
        }
        prepare()
    }

    /// The user committed `second` after `first`. The next list of the words after `first` has it. Not on the main thread.
    func learnPair(_ first: String, _ second: String) {
        Self.ends.sync {
            keep(Use(kind: .pair(first: first), text: second, off: []))
            write()
        }
        prepare()
    }

    /// The user took a row of the table. The next list of its code has it higher if it was not the first result. Not on the main thread.
    /// - Returns: false if something waits, because the database is not available
    func learnPick(_ pick: Pick, _ off: LimeLearn.Off) -> Bool {
        defer { prepare() }
        return Self.ends.sync {
            keep(Use(kind: .pick(pick), text: pick.word, off: off))
            write()
            return waiting == 0
        }
    }

    /// Writes a decision of the user about a phrase or a pair at once, after the uses that wait. Not on the main thread.
    /// - Returns: false means that nothing changed, because the database is not ready
    func decide(_ work: (URL) throws -> Void) -> Bool {
        let isDone = Self.ends.sync { () -> Bool in
            write()
            // The decision comes after the words before it. They can still wait after the time of one write.
            guard lock.withLock({ batches.isEmpty && uses.allSatisfy { $0.pick != nil } }) else { return false }
            for attempt in 1...Self.decisionTries {
                if attempt > 1 { Thread.sleep(forTimeInterval: Self.pause) }
                guard !isOnHold() else { continue }
                do {
                    let done = try database.gate.useNow { () -> Bool in
                        guard try database.readNow(within: Self.longestWait, FirstStart.canSearch) == true else { return false }
                        try work(URL(fileURLWithPath: database.path))
                        return true
                    }
                    if done == true { return true }
                } catch {
                    NSLog("LdSearch: a decision of the user is not saved: %@", "\(error)")
                    guard let failure = error as? LimeLd.Failure, failure.code == LIME_DATABASE_BUSY else { return false }
                }
            }
            return false
        }
        if isDone {
            lock.withLock { session }?.tableChanged()
            prepare()
        }
        return isDone
    }

    /// Returns when the inputs that ended are in the database, or when this is not possible now. Not on the main thread.
    func finishWriting() { Self.ends.sync { write() } }

    private func keep(_ batch: LimeLearn?) {
        guard let batch else { return }
        let next = lock.withLock { () -> LdSearch? in
            if successor == nil { batches.append(batch) }
            return successor
        }
        next?.keep(batch)
    }

    private func keep(_ phrase: String, isPicked: Bool, _ off: LimeLearn.Off) {
        keep(Use(kind: .phrase(isPicked: isPicked), text: phrase, off: off))
    }

    private func keep(_ use: Use) {
        let next = lock.withLock { () -> LdSearch? in
            if successor == nil { uses.append(use) }
            return successor
        }
        next?.keep(use)
    }

    private var waiting: Int {
        let (own, next) = lock.withLock { (batches.count + uses.count, successor) }
        return own + (next?.waiting ?? 0)
    }

    private static func generation(_ db: Database) throws -> Int {
        guard try db.tableExists("metadata") else { return 0 }
        return try Int.fetchOne(db, sql: "SELECT value FROM metadata WHERE key='generation'") ?? 0
    }

    /// Right after the file is open.
    func noteData() {
        guard let number = try? database.read(Self.generation) else { return }
        lock.withLock { generation = number }
    }

    /// The file is open again, in `new`. With the same data, what waits goes there, in front of what `new` has, and also what comes here later.
    /// Words of other data are cleared. After `close`. It does not wait.
    func hand(to new: LdSearch) {
        Self.ends.async { [self] in
            let other = new.lock.withLock { new.generation }
            let moved = lock.withLock { () -> (uses: [Use], batches: [LimeLearn]) in
                defer {
                    uses = []
                    batches = []
                }
                if let mine = generation, let other, mine != other { isForgotten = true }
                guard !isForgotten else { return ([], []) }
                successor = new
                return (uses, batches)
            }
            guard !moved.uses.isEmpty || !moved.batches.isEmpty else { return }
            new.lock.withLock {
                new.uses.insert(contentsOf: moved.uses, at: 0)
                new.batches.insert(contentsOf: moved.batches, at: 0)
            }
            new.write()
        }
    }

    /// For the end of an input, while iOS lets the process run: tries again while words wait, at the longest for `seconds`, and then calls
    /// `done`. Between the tries, the queues are free.
    func whenWritten(within seconds: TimeInterval, _ done: @escaping () -> Void) {
        let end = ProcessInfo.processInfo.systemUptime + seconds
        func attempt() {
            guard self.waiting > 0, ProcessInfo.processInfo.systemUptime < end else { return done() }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + Self.endPause) {
                self.finishWriting()
                attempt()
            }
        }
        attempt()
    }

    /// Only on `ends`; retries do not make a key or search wait for a long pause.
    private func write() {
        if let next = lock.withLock({ successor }) { return next.write() }
        let before = waiting
        let end = ProcessInfo.processInfo.systemUptime + Self.longestRetry
        while waiting > 0 {
            guard writeOnce(until: end), ProcessInfo.processInfo.systemUptime + Self.pause < end else { break }
            Thread.sleep(forTimeInterval: Self.pause)
        }
        let left = waiting
        if left == 0 || left < before { delay = 0 }
        guard left > 0 else { return }
        NSLog("LdSearch: %ld inputs are not in the database yet, and wait", left)
        tryLater()
    }

    /// Only contention or a closed file is tried again at once. An unfinished first start waits for tryLater.
    private func writeOnce(until end: TimeInterval) -> Bool {
        // Without the file no new try at once can help, and SQLite gives only errors for a database that was deleted while it was open. What waits
        // stays, for a later try.
        guard !isOnHold(), FileManager.default.fileExists(atPath: database.path) else { return false }
        var scores = raiseScores(until: end)
        do {
            // Neither this process nor another one can replace the file during it.
            let status = try database.gate.useNow { () -> (unavailable: Bool, canWrite: Bool) in
                let read = try database.readNow(within: Self.longestWait) { (try FirstStart.canSearch($0), try Self.generation($0)) }
                guard let read else { return (true, false) }
                let (canWrite, number) = read
                lock.withLock { generation = number }
                // The first start takes learned rows from tables. Phrases and pairs have no table row, so they wait here too.
                guard canWrite else { return (false, false) }
                // Nothing later may be written before the pick that found the database busy.
                guard !scores.isBusy else { return (false, true) }
                try write(to: URL(fileURLWithPath: database.path), leaving: scores.failed, until: end)
                return (false, true)
            } ?? (unavailable: true, canWrite: false)
            if status.unavailable { return true }
            if let error = scores.error { NSLog("LdSearch: a pick waits: %@", "\(error)") }
            return status.canWrite && scores.isBusy
        } catch {
            NSLog("LdSearch: the phrases wait: %@", "\(error)")
            return Self.isBusy(error)
        }
    }

    /// Another writer has the database. Only then a new try can help soon.
    private static func isBusy(_ error: Error) -> Bool {
        if let error = error as? DatabaseError { return error.resultCode == .SQLITE_BUSY || error.resultCode == .SQLITE_LOCKED }
        return (error as? LimeLd.Failure)?.code == Int(LIME_DATABASE_BUSY)
    }

    private func tryLater() {
        guard !isTryPlanned else { return }
        isTryPlanned = true
        delay = min(max(delay * 2, 1), Self.longestDelay)
        Self.ends.asyncAfter(deadline: .now() + delay) { [self] in
            isTryPlanned = false
            write()
        }
    }

    private struct ScoreAttempt {
        var failed = Set<UUID>()
        var error: Error?
        var isBusy = false
    }

    /// A pick that fails stays queued, and the later ones get their own attempt. After a busy database they wait too, in their order.
    private func raiseScores(until end: TimeInterval) -> ScoreAttempt {
        let picks = lock.withLock { uses.compactMap { use in use.pick.map { (use.id, $0) } } }
        var result = ScoreAttempt()
        for (id, pick) in picks {
            guard ProcessInfo.processInfo.systemUptime < end else { break }
            do {
                guard try raiseScore(pick) else { continue }
                lock.withLock { uses.removeAll { $0.id == id } }
            } catch {
                result.failed.insert(id)
                if result.error == nil { result.error = error }
                guard !Self.isBusy(error) else {
                    result.isBusy = true
                    break
                }
            }
        }
        return result
    }

    /// In the order of the inputs. It stops at the first failure, so that no later word is written before an earlier one. Only a pick that
    /// failed above is left out. At least one use and one batch are tried, also after slow picks.
    private func write(to live: URL, leaving failedPicks: Set<UUID>, until end: TimeInterval) throws {
        let pending = lock.withLock { uses.filter { !failedPicks.contains($0.id) } }
        for (index, use) in pending.enumerated() {
            guard index == 0 || ProcessInfo.processInfo.systemUptime < end else { break }
            let batch = try LimeLearn(database: live, off: use.off)
            let isUsed = switch use.kind {
            case .phrase(let isPicked): batch.addPhrase(use.text, isPicked: isPicked)
            case .pair(let first): batch.addPair(first, use.text)
            case .pick(let pick): batch.addPlace(pick.table, pick.code, pick.word)
            }
            if isUsed { keep(batch) }
            lock.withLock { uses.removeAll { $0.id == use.id } }
        }
        for (index, batch) in lock.withLock({ batches }).enumerated() {
            guard index == 0 || ProcessInfo.processInfo.systemUptime < end else { break }
            do {
                try batch.apply(to: live)
            } catch let error as LimeLd.Failure where error.code == LIME_OUTDATED {} // A restore came after it.
            lock.withLock { batches.removeAll { $0 === batch } }
        }
    }

    /// The words that can follow a text. It needs no session, so each table can use it. Not on the main thread.
    /// - Parameters:
    ///   - text: the original text before the cursor. It ends with `word`.
    ///   - word: the last commit
    /// - Returns: nil means: use the related words of the table
    func nextWords(after text: String, word: String, limit: Int) -> [LimeNext.Word]? {
        guard !isOnHold() else { return nil }
        // `close` runs only while nobody reads, so it finds each handle that this opens.
        return database.gate.useNow { () -> [LimeNext.Word]? in
            nextLock.lock()
            defer { nextLock.unlock() }
            do {
                guard try database.readNow(within: Self.longestWait, FirstStart.isNeeded) == false else { return nil }
                if next == nil { next = try LimeNext(database: URL(fileURLWithPath: database.path)) }
                return try next?.words(after: text, last: word.unicodeScalars.count, limit: limit)
            } catch {
                if (error as? LimeLd.Failure)?.code != Int(LIME_DATABASE_BUSY) {
                    NSLog("LdSearch: the related words of the table are used: %@", "\(error)")
                }
                guard Self.isDamage(error) else { return nil }
                next?.close()
                next = nil
                return nil
            }
        } ?? nil
    }

    /// Before lime.db is replaced. The gate of the database must be closed, or this thread uses it.
    func close() {
        nextLock.withLock {
            next?.close()
            next = nil
        }
        let last = lock.withLock { () -> LimeLd? in
            defer {
                session = nil
                options = nil
            }
            // The next session does not know the picks before it.
            if input.picks > 0 { input.isForeign = true } else { session?.end() }
            return session
        }
        guard let last else { return }
        keep(last.finish(lock.withLock { off }))
        last.close()
    }

    /// Another database takes the place of the old one. What the user typed before does not belong to it. After `close`.
    func forgetPhrases() {
        Self.ends.sync {
            lock.withLock {
                input.picks = 0
                input.committed = ""
                input.isForeign = false
                isForgotten = true
                batches.removeAll()
                uses.removeAll()
            }
        }
    }

    /// The lists have 快拼: the switch is on, and lime-core found the index in the model.
    var hasQuick: Bool { lock.withLock { session?.quick == .ready } }

    /// The inputs that are not in the database yet
    var _waitingForTesting: Int { waiting }

    var _hasSessionForTesting: Bool { lock.withLock { session != nil } }
}
