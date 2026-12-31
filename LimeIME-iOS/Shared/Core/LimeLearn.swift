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

/// Phrases that wait for `ngram` of lime.db. The rules are in native/lime-core/include/lime_learn.h. LimeLearn.java is the same for Android.
final class LimeLearn {
    /// The switches of the user that are off. lime-core keeps none, so each batch gets them.
    struct Off: OptionSet, Equatable {
        let rawValue: Int32
        /// 自動學習新詞: only phrases that the table, the model or the learning has
        static let newPhrases = Off(rawValue: LIME_LEARN_KNOWN_ONLY)
        /// 啟動自建關聯字
        static let pairs = Off(rawValue: LIME_LEARN_NO_PAIRS)
    }

    private let batch: OpaquePointer
    private let lock = NSLock()

    init(_ batch: OpaquePointer) { self.batch = batch }

    /// For phrases that no session has.
    /// - Parameters:
    ///   - database: the live `lime.db`
    ///   - off: the switches that are off
    init(database: URL, off: Off) throws {
        var batch: OpaquePointer?
        let result = LimeLd.withText(database.path) { lime_learn_batch($0, off.rawValue, &batch) }
        guard result.code == LIME_OK, let batch else { throw LimeLd.Failure(result) }
        self.batch = batch
    }

    deinit { lime_learn_free(batch) }

    /// One use of a phrase. lime-core has the rules for the text: a text that is no phrase has no effect, for example an emoji.
    /// - Parameter isPicked: the user picked it from a list of LIME. Otherwise LIME joined it from several picks.
    func addPhrase(_ phrase: String, isPicked: Bool) -> Bool {
        lock.withLock { LimeLd.withText(phrase) { lime_learn_phrase(batch, $0, isPicked ? 1 : 0) }.code == LIME_OK }
    }

    /// One use of a pair: the user committed `second` after `first`, the complete text before. It returns false if lime-core does not take such texts.
    func addPair(_ first: String, _ second: String) -> Bool {
        lock.withLock { LimeLd.withText(first) { first in LimeLd.withText(second) { lime_learn_pair(batch, first, $0) } }.code == LIME_OK }
    }

    /// One use of a row in the list of its code. LIME counts each pick that takes all keys, as LIME 6 does. `code` and `word` are the texts of the row in the table.
    func addPlace(_ table: String, _ code: String, _ word: String) -> Bool {
        lock.withLock {
            LimeLd.withText(table) { table in
                LimeLd.withText(code) { code in LimeLd.withText(word) { lime_learn_place(batch, table, code, $0) } }
            }.code == LIME_OK
        }
    }

    /// Writes all phrases in one transaction, or none. `LIME_OUTDATED`: a restore came after these inputs, so do not try it again. After
    /// each other error, a later try is possible. No phrase counts two times.
    ///
    /// Only the keyboard types, so each use also waits for the database of the app (`TableSyncEngine`).
    func apply(to database: URL) throws {
        let result = lock.withLock { LimeLd.withText(database.path) { lime_learn_apply($0, batch, 1) } }
        guard result.code == LIME_OK else { throw LimeLd.Failure(result) }
    }
}

/// How often the user took a row. lime-core counts it in `ngram`, with the context `@#table/code`, and the lists of
/// all input methods use it. LIME only reads it here. `score` of the table has the picks of LIME 6 and of the time before `FirstStart.canSearch`.
enum LimePicks {
    /// The number for a row as SQL. `row` is the name of the input table in the query.
    static func number(_ table: String, row: String, in db: Database) throws -> String {
        let score = "coalesce(\(row).score,0)"
        guard try db.tableExists("ngram") else { return score }
        let count = "coalesce((SELECT n.userscore FROM ngram AS n WHERE n.context='@#\(table)/'||\(row).code AND n.word=\(row).word),0)"
        // After an import, the first start runs again and takes the larger number.
        return try FirstStart.canSearch(db) ? count : "max(\(score),\(count))"
    }

    /// The larger number of a row, for everything that `lime_learning_update` reads later. It never lowers a count.
    static func largest(_ table: String, row: String, in db: Database) throws -> String {
        "max(coalesce(\(row).score,0),\(try number(table, row: row, in: db)))"
    }

    /// Forgets the picks of one table. These are exactly the statements of lime_learn.h above `lime_learning_forget_table`, for the transaction that
    /// replaces the table, so a failed import keeps the old table and its learning. After the commit, call `dataChanged`. Only for the file of the
    /// app: the keyboard follows with the next exchange.
    static func forget(_ table: String, in db: Database) throws {
        if try db.tableExists("lime_core") { try db.execute(sql: "DELETE FROM lime_core WHERE key=?", arguments: [waits + table]) }
        guard try db.tableExists("ngram") else { return }
        try db.execute(sql: """
            CREATE TABLE IF NOT EXISTS lime_core(key TEXT PRIMARY KEY, value TEXT);
            DELETE FROM ngram WHERE context>='@#\(table)/' AND context<'@#\(table)0' AND instr(context,' #\(table)/')=0 AND customorder IS NULL;
            UPDATE ngram SET userscore=0 WHERE context>='@#\(table)/' AND context<'@#\(table)0' AND instr(context,' #\(table)/')=0;
            DELETE FROM lime_core WHERE key='lime_forgotten_scores/\(table)' OR key>='lime_place/@#\(table)/' AND key<'lime_place/@#\(table)0';
            INSERT OR REPLACE INTO lime_core(key,value) VALUES('lime_forgotten/\(table)',
              max(coalesce((SELECT CAST(value AS INTEGER)+1 FROM lime_core WHERE key='lime_forgotten/\(table)'),1),
              CAST(strftime('%s','now') AS INTEGER)-1577836800));
            """)
    }

    /// A key of `lime_core`: the learned rows of this table still wait for `lime_learning_forget_table`.
    private static let waits = "lime_forget/"

    /// The user removes a table with its learned words. In the transaction that empties the table. The function of lime-core opens the file, so
    /// `forgetWaiting` comes after the commit. A stop or an error before that leaves this mark, and the next start tries again.
    static func forgetLater(_ table: String, in db: Database) throws {
        try db.execute(sql: "CREATE TABLE IF NOT EXISTS lime_core(key TEXT PRIMARY KEY, value TEXT)")
        try db.execute(sql: "INSERT OR REPLACE INTO lime_core(key,value) VALUES(?,'1')", arguments: [waits + table])
    }

    static func isWaiting(_ table: String, in db: Database) throws -> Bool {
        try db.tableExists("lime_core") && Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM lime_core WHERE key=?)", arguments: [waits + table]) ?? false
    }

    /// Not inside a transaction. An error is in the log, and the table keeps its mark.
    static func forgetWaiting(_ database: ReplaceableDatabaseQueue, at file: URL) {
        do {
            let keys = try database.read { db in
                try db.tableExists("lime_core")
                    ? String.fetchAll(db, sql: "SELECT key FROM lime_core WHERE key>=? AND key<'lime_forget0'", arguments: [waits]) : []
            }
            for key in keys {
                try check { path in withText(String(key.dropFirst(waits.count))) { lime_learning_forget_table(path, $0) } }(file)
                try database.write(.none) { try $0.execute(sql: "DELETE FROM lime_core WHERE key=?", arguments: [key]) }
            }
        } catch {
            NSLog("LimeDB: the learned rows of a removed table stay until the next try: %@", "\(error)")
        }
    }

    /// The user installed or removed the input method of this table. After the commit of the change. See lime_table_decide.
    static func decide(_ table: String, removed: Bool, in file: URL) {
        do {
            try check { path in withText(table) { lime_table_decide(path, $0, removed ? 1 : 0) } }(file)
        } catch {
            NSLog("LimeDB: the decision about a table was not written: %@", "\(error)")
        }
    }

    /// LIME changed learned data with its own SQL. See lime_data_changed.
    static func dataChanged(in file: URL) {
        do {
            try check { lime_data_changed($0) }(file)
        } catch {
            NSLog("LimeDB: lime_data_changed failed: %@", "\(error)") // The change goes with the next full run of the sync.
        }
    }

    private static func withText<T>(_ text: String, _ work: (LimeUtf8) -> T) -> T { LimeLd.withText(text, work) }

    private static func check(_ call: @escaping (LimeUtf8) -> LimeResult) -> (URL) throws -> Void {
        { file in
            let result = withText(file.path, call)
            if result.code != LIME_OK { throw LimeLd.Failure(result) }
        }
    }

    /// The user corrected a row of a table, or a pair with `table` empty. Its uses go to the new texts. LIME changes the row first. Only for the file of the app, and
    /// not in a transaction of LIME.
    static func move(_ table: String, from old: (String, String), to new: (String, String), in database: URL) throws {
        func withTexts(_ pair: (String, String), _ work: (LimeUtf8, LimeUtf8) -> LimeResult) -> LimeResult {
            LimeLd.withText(pair.0) { first in LimeLd.withText(pair.1) { work(first, $0) } }
        }
        for attempt in 1...10 {
            let result = withTexts((database.path, table)) { file, table in
                withTexts(old) { first, second in withTexts(new) { lime_learning_move(file, table, first, second, $0, $1, -1) } }
            }
            if result.code == LIME_OK { return }
            // Nothing moved, and the same call is safe again.
            guard result.code == LIME_DATABASE_BUSY, attempt < 10 else { throw LimeLd.Failure(result) }
            Thread.sleep(forTimeInterval: 0.1)
        }
    }
}

/// The phrases that the user adds with 記住新詞 or removes with ×, in the file of the keyboard. The exchange brings them to the app. The rules are in
/// native/lime-core/include/lime_phrases.h. Not on the main thread, and not in a transaction of LIME.
enum LimePhrases {
    /// One character and its complete code in the table
    struct Unit: Equatable {
        var key: String, character: String
    }

    /// Also for a phrase that the user removed. It counts as one use too, so that it is stronger than a phrase that LIME learned once.
    /// `LIME_ARGUMENT`: no phrase for lime-core, or a Chinese character without a code
    static func add(_ units: [Unit], table: String, in database: URL) throws {
        try call(units, table, database) { lime_phrase_add($0, $1, $2, $3, Int32(LIME_PHRASE_COUNT_USE | LIME_PHRASE_KEYBOARD), -1, nil) }
    }

    /// The search does not give the text any more, for all keys and in each table, and the learning does not bring it back.
    static func block(_ text: String, table: String, in database: URL) throws {
        try call(text.unicodeScalars.map { Unit(key: "", character: String($0)) }, table, database) {
            lime_phrase_block($0, $1, $2, $3, Int32(LIME_PHRASE_KEYBOARD), -1, nil)
        }
    }

    /// The text has a Chinese character of the tables. `phonetic` has some of the private use area.
    static func hasChinese(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.properties.isIdeographic || $0.properties.generalCategory == .privateUse }
    }

    private static func call(_ units: [Unit], _ table: String, _ database: URL,
                             _ work: (LimeUtf8, LimeUtf8, UnsafePointer<LimeUnit>?, Int) -> LimeResult) throws {
        // The C functions read all texts during the call only.
        let bytes = units.flatMap { [Array($0.key.utf8), Array($0.character.utf8)] }, all = bytes.flatMap { $0 }
        let result = all.withUnsafeBytes { buffer -> LimeResult in
            let start = buffer.bindMemory(to: CChar.self).baseAddress
            var place = 0
            let texts = bytes.map { text -> LimeUtf8 in
                defer { place += text.count }
                return LimeUtf8(data: start.map { $0 + place }, size: text.count)
            }
            let list = units.indices.map { LimeUnit(key: texts[2 * $0], character: texts[2 * $0 + 1]) }
            return LimeLd.withText(database.path) { file in LimeLd.withText(table) { work(file, $0, list, list.count) } }
        }
        guard result.code == LIME_OK else { throw LimeLd.Failure(result) }
    }
}
