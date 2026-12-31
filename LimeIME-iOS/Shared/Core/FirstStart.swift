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

/// The `lime.db` that comes with LIME: empty input tables, the language model in `ngram`, and the supplied related words. The model exists
/// only in a build with the file of scripts/phone_database.py (LIME7_MODEL). Only the app has the file. The keyboard is in the folder PlugIns of the app, and reads
/// it there, so that it is not there twice.
enum SuppliedDatabase {
    static let appBundle: Bundle = {
        let bundle = Bundle.main
        guard bundle.bundleURL.pathExtension == "appex" else { return bundle }
        return Bundle(url: bundle.bundleURL.deletingLastPathComponent().deletingLastPathComponent()) ?? bundle
    }()

    /// The tests give another file.
    static var url = appBundle.url(forResource: "lime", withExtension: "db") {
        didSet { (modelVersion, wordsNumber) = (readModelVersion(), readWordsNumber()) }
    }

    /// `ngram_data`, a larger number for each new model. 0: the file has no model. Then LIME searches only in the tables.
    private(set) static var modelVersion = readModelVersion()

    /// `words_data`, a larger number for each new list of English words. 0: the file has none.
    private(set) static var wordsNumber = readWordsNumber()

    private static func readWordsNumber() -> Int {
        guard let url else { return 0 }
        var configuration = Configuration()
        configuration.readonly = true
        guard let queue = try? DatabaseQueue(path: url.path, configuration: configuration) else { return 0 }
        defer { try? queue.close() }
        let number = try? queue.read { db in try Int.fetchOne(db, sql: "SELECT CAST(value AS INTEGER) FROM metadata WHERE key='words_data'") }
        return (number ?? nil) ?? 0
    }

    static var hasModel: Bool { modelVersion > 0 }

    private static func readModelVersion() -> Int {
        guard let url else { return 0 }
        do {
            var configuration = Configuration()
            configuration.readonly = true
            let queue = try DatabaseQueue(path: url.path, configuration: configuration)
            defer { try? queue.close() }
            return try queue.read { db in
                guard try db.tableExists("ngram"), try db.tableExists("metadata") else { return 0 }
                return try Int.fetchOne(db, sql: "SELECT CAST(value AS INTEGER) FROM metadata WHERE key='ngram_data'") ?? 0
            }
        } catch {
            NSLog("SuppliedDatabase: it cannot be read: \(error)")
            return 0
        }
    }
}

/// Brings `lime.db` to the present language model: after an update of LIME, a restore, an import, or for a database of LIME 6. It has these
/// parts: right toneless codes, the learned words of the tables in `ngram`, the supplied rows of `ngram`, and no supplied pairs in `related`.
///
/// It works on the live file, in short transactions, while the user types. The supplied pairs of `related` go at the end, because the model
/// replaces them. Each part can run again without a change, so a stop at any time
/// is safe, and the next start does the rest. The first two parts are quick. After them, lime-core searches in the tables and in the learned
/// words, and the model comes while the user types. The app and the keyboard do it for
/// their own file, not on the main thread. FirstStart.java is the same for Android.
enum FirstStart {
    /// The end of all parts, in `metadata`. A backup of LIME 6 does not have it. The value is the `ngram_data` of the model.
    private static let mark = "lime_first_start"
    /// The end of the mark after the quick parts. The number before it is still 0.
    private static let tablesReady = " tables"
    private static let toneless = "replace(replace(replace(replace(replace(code,'3',''),'4',''),'6',''),'7',''),' ','')"
    private static let attempts = 3
    /// So a pick of the user waits only a moment.
    private static let rowsAtOnce = 2000
    /// Its age is the time since lime-core refused the database.
    private static let failedName = "first_start.failed"
    private static let pause: TimeInterval = 24 * 60 * 60

    /// The time in the background has ended. The next start does the rest.
    struct Stopped: Error {}

    /// Any thread can stop the work with it.
    final class Stop {
        private let lock = NSLock()
        private var isSet = false

        func set() { lock.withLock { isSet = true } }

        fileprivate var isRequested: Bool { lock.withLock { isSet } }

        fileprivate func check() throws { if isRequested { throw Stopped() } }
    }

    /// lime-core can search in the tables: the toneless codes are right, and `ngram` is there, maybe still without the model.
    static func canSearch(_ db: Database) throws -> Bool {
        guard try db.tableExists("metadata"), try db.tableExists("ngram") else { return false }
        let value = try String.fetchOne(db, sql: "SELECT CAST(value AS TEXT) FROM metadata WHERE key=?", arguments: [mark]) ?? ""
        return value.hasSuffix(tablesReady) || Int(value) ?? 0 > 0
    }

    /// The work is not complete. The search can be possible already, see `canSearch`.
    static func isNeeded(_ db: Database) throws -> Bool {
        guard try db.tableExists("metadata"), try db.tableExists("ngram") else { return true }
        // A backup of LIME 7 has the mark, but not the rows of the model and not their number.
        for key in [mark, "ngram_data"] {
            let number = try Int.fetchOne(db, sql: "SELECT CAST(value AS INTEGER) FROM metadata WHERE key=?", arguments: [key]) ?? 0
            if number < max(SuppliedDatabase.modelVersion, 1) { return true }
        }
        return false
    }

    /// Call it in the transaction of an import. Its toneless codes can be wrong, and it can have learned words.
    static func runAgain(in db: Database) throws {
        if let file = try String.fetchOne(db, sql: "SELECT file FROM pragma_database_list WHERE name='main'"), !file.isEmpty {
            endPause(live: URL(fileURLWithPath: file))
        }
        if try db.tableExists("metadata") { try db.execute(sql: "DELETE FROM metadata WHERE key=?", arguments: [mark]) }
    }

    /// An error of lime-core can come again with each try. So LIME itself tries it only once in a day, or after an import or a restore.
    static func isPaused(live: URL) -> Bool {
        guard let last = (try? FileManager.default.attributesOfItem(atPath: failed(live).path))?[.modificationDate] as? Date else { return false }
        return (0..<pause).contains(Date().timeIntervalSince(last))
    }

    /// Other data are there, so the reason of the last error can be gone.
    static func endPause(live: URL) { try? FileManager.default.removeItem(at: failed(live)) }

    private static func failed(_ live: URL) -> URL { live.deletingLastPathComponent().appendingPathComponent(failedName) }

    /// A full phone, too little memory, a busy database or a file that cannot be opened now are no fault of the data.
    private static func canGoAway(_ result: LimeCore.Result) -> Bool {
        [LIME_DISK_FULL, LIME_IO, LIME_READ_ONLY, LIME_BUSY, LIME_DATABASE_BUSY, LIME_CANCELLED].contains { $0 == result.code }
            || result.code == LIME_SQLITE && [5, 6, 7, 10, 14].contains(result.sqlite & 0xFF)
    }

    /// The supplied lime.db has newer English words than this database, or this database has none. lime-core brings them with the model,
    /// also if the model is there already. The conditions are the ones of lime-core.
    static func needsWords(_ db: Database) throws -> Bool {
        let supplied = SuppliedDatabase.wordsNumber
        guard supplied > 0 else { return false }
        guard try db.tableExists("metadata"), try db.tableExists("dictionary"),
              try db.columns(in: "dictionary").contains(where: { $0.name == "score" }) else { return true }
        return try Int.fetchOne(db, sql: """
            SELECT 1 FROM metadata WHERE key='words_data' AND CAST(value AS INTEGER)>=? AND EXISTS(SELECT 1 FROM dictionary)
            """, arguments: [supplied]) == nil
    }

    /// Call it if `isNeeded` says so, while nobody can replace the file. After it, make a new `SearchServer`.
    ///
    /// It returns false if an import came each time. Try again later, at the latest with the next start.
    /// - Parameter step: The tests stop the work at these places.
    static func run(live: URL, stop: Stop = Stop(), step: (String) throws -> Void = { _ in }) throws -> Bool {
        guard let supplied = SuppliedDatabase.url, SuppliedDatabase.hasModel else { return false }
        do {
            let queue = try SyncDatabaseConnection(databaseURL: live)
            let onlyWords = try queue.read { try !isNeeded($0) && needsWords($0) } // Else the model brings the words.
            try queue.close()
            if onlyWords {
                try stop.check()
                log(try LimeCore.renewModel(database: live, supplied: supplied, progress: { _, _, _ in !stop.isRequested }).orThrow())
                endPause(live: live)
                return true
            }
            for _ in 0..<attempts where try attempt(live, supplied, stop, step) {
                endPause(live: live)
                return true
            }
            return false
        } catch let error as LimeCore.Failure {
            try stop.check()
            if !canGoAway(error.result) { try? Data([1]).write(to: failed(live)) }
            throw error
        }
    }

    private static func attempt(_ live: URL, _ supplied: URL, _ stop: Stop, _ step: (String) throws -> Void) throws -> Bool {
        let goesOn: LimeCore.Progress = { _, _, _ in !stop.isRequested }
        try stop.check()
        var last = DispatchTime.now().uptimeNanoseconds, times: [String] = []
        func time(_ part: String) {
            let now = DispatchTime.now().uptimeNanoseconds
            times.append("\(part) \((now - last) / 1_000_000)")
            last = now
        }
        defer { NSLog("FirstStart: ms: \(times.joined(separator: ", "))") }
        let connection = try SyncDatabaseConnection(databaseURL: live)
        defer { try? connection.close() }
        // An import deletes it, and then all of the work must run again.
        var turn = "0 \(UUID().uuidString)"
        try connection.write { db in
            // After a stop or an update of LIME, the search goes on during the work.
            if try canSearch(db) { turn += tablesReady }
            // The same table as in lime-core. A LIME 6 database does not have it.
            try db.execute(sql: "CREATE TABLE IF NOT EXISTS metadata(key TEXT PRIMARY KEY, value TEXT)")
            try db.execute(sql: "INSERT OR REPLACE INTO metadata(key,value) VALUES(?,?)", arguments: [mark, turn])
            // A very old backup can be without the column.
            if try db.tableExists("phonetic"), try db.columns(in: "phonetic").contains(where: { $0.name == "code3r" }) {
                try db.execute(sql: "UPDATE phonetic SET code3r=\(toneless) WHERE word IS NOT NULL AND code3r IS NOT \(toneless)")
            }
        }
        time("code3r")
        try step("code3r")
        try stop.check()
        // It makes `ngram` if the database does not have it.
        log(try LimeCore.updateLearning(database: live, progress: goesOn).orThrow())
        if !turn.hasSuffix(tablesReady) {
            let isOwn = try connection.write { db in
                try db.execute(sql: "UPDATE metadata SET value=? WHERE key=? AND value=?", arguments: [turn + tablesReady, mark, turn])
                return db.changesCount > 0
            }
            guard isOwn else { return false }
            turn += tablesReady
            // A pick that came between the two steps is only in the tables. From now on each pick comes to `ngram`.
            log(try LimeCore.updateLearning(database: live, progress: goesOn).orThrow())
        }
        time("learning")
        try step("learning")
        try stop.check()
        log(try LimeCore.renewModel(database: live, supplied: supplied, progress: goesOn).orThrow())
        time("model")
        try step("model")
        try stop.check()
        try removeSuppliedPairs(connection, stop)
        time("supplied pairs")
        return try connection.write { db in
            try db.execute(sql: "UPDATE metadata SET value=? WHERE key=? AND value=?", arguments: [String(SuppliedDatabase.modelVersion), mark, turn])
            return db.changesCount > 0
        }
    }

    /// The pairs that LIME supplied and the user never picked. The list of the released versions knows them by both words and the number. All
    /// others belong to the user and stay, also without a use. Each step reads and removes in one transaction, so an edit in between counts.
    private static func removeSuppliedPairs(_ connection: SyncDatabaseConnection, _ stop: Stop) throws {
        guard try connection.read({ try $0.tableExists("related") }) else { return }
        var last: Int64? = Int64.min
        while let start = last {
            try stop.check()
            last = try connection.write { db in
                // GRDB stops the app if a value of a file has an unexpected type, so all are cast.
                let rows = try Row.fetchAll(db, sql: """
                    SELECT _id, CAST(ifnull(pword,'') AS TEXT), CAST(ifnull(cword,'') AS TEXT), CAST(ifnull(basescore,0) AS INTEGER)
                    FROM related WHERE _id>? AND CAST(ifnull(score,0) AS INTEGER)<=0 ORDER BY _id LIMIT ?
                    """, arguments: [start, rowsAtOnce])
                let delete = try db.makeStatement(sql: "DELETE FROM related WHERE _id=?")
                for row in rows where NextWords.Supplied.has(row[1], row[2], row[3]) { try delete.execute(arguments: [row[0] as Int64]) }
                return rows.last.map { $0[0] }
            }
        }
    }

    /// The lines have names of tables and numbers, and no word of the user.
    private static func log(_ result: LimeCore.Result) {
        for line in result.lines { NSLog("FirstStart: %@", "\(line)") }
    }
}

/// What lime-core keeps in `lime.db` for the exchange of the learned rows between the keyboard and the app.
enum LearnedRows {
    /// For a backup, before it takes the place of the database of the app. What waits in the keyboard from before has no effect then.
    static func restored(_ copy: URL, live: URL) throws {
        let connection = try SyncDatabaseConnection(databaseURL: copy)
        do {
            defer { try? connection.close() }
            // lime-core needs the table, and a backup of LIME 6 does not have it.
            try connection.write { try $0.execute(sql: "CREATE TABLE IF NOT EXISTS metadata(key TEXT PRIMARY KEY, value TEXT)") }
        }
        let result = LimeLd.withText(copy.path) { copy in LimeLd.withText(live.path) { lime_learning_restored(copy, $0) } }
        guard result.code == LIME_OK else { throw LimeLd.Failure(result) }
    }

    /// For each copy of the database of the app that becomes the one of the keyboard, before anybody uses it: it gets its own name, and
    /// nothing of the app waits in it. A database of LIME 6 has no names yet.
    static func startAgain(in copy: URL) throws {
        let connection = try SyncDatabaseConnection(databaseURL: copy)
        let isLime7: Bool
        do {
            defer { try? connection.close() }
            isLime7 = try connection.read { try $0.tableExists("ngram") }
        }
        guard isLime7 else { return }
        let result = LimeLd.withText(copy.path) { lime_learning_adopt($0) }
        guard result.code == LIME_OK else { throw LimeLd.Failure(result) }
    }
}
