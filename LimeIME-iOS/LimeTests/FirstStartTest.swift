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

import GRDB
import XCTest
@testable import LimeIME

/// A `lime.db` that comes with LIME and has a made-up language model. `version` is `ngram_data`.
func makeSuppliedDatabase(_ file: URL, words: [(context: String, word: String, score: Double)] = [("", "你", -2.2)], version: Int = 1) throws {
    let shipped = RepositoryFiles.url("Database/lime.db")
    try? FileManager.default.removeItem(at: file)
    try FileManager.default.copyItem(at: shipped, to: file)
    let queue = try DatabaseQueue(path: file.path)
    try queue.write { db in
        try db.execute(sql: """
            CREATE TABLE ngram(context TEXT NOT NULL,word TEXT NOT NULL,basescore REAL,userscore INTEGER NOT NULL DEFAULT 0,customorder INTEGER,
                PRIMARY KEY(context,word)) WITHOUT ROWID;
            CREATE INDEX imported ON ngram(customorder) WHERE customorder IS NOT NULL;
            CREATE TABLE metadata(key TEXT PRIMARY KEY,value TEXT);
            INSERT INTO metadata VALUES('model','3'),('ngram_schema','3'),('ngram_data','\(version)');
            DELETE FROM related;
            """)
        for row in words {
            try db.execute(sql: "INSERT INTO ngram(context,word,basescore) VALUES(?,?,?)", arguments: [row.context, row.word, row.score])
        }
    }
    try queue.close()
}

/// True if the app published all that is in its database.
func isPublished(_ database: URL) throws -> Bool {
    let queue = try DatabaseQueue(path: database.path)
    defer { try? queue.close() }
    return try queue.read { db in try LastPublication.isThere(in: db) && !LastPublication.isBehind(in: db) }
}

/// The folder of the app as LIME 6 left it: with a copy of the published database, and without the notes of LIME 7.
@discardableResult
func leaveSnapshotOfLime6(_ database: URL) throws -> URL {
    waitForFirstStarts() // LIME 6 has none, and its publication discards this copy.
    let snapshot = SyncPaths.oldSnapshot(database.deletingLastPathComponent())
    DatabaseFile.discard(snapshot)
    let queue = try DatabaseQueue(path: database.path)
    defer { try? queue.close() }
    try queue.writeWithoutTransaction { db in
        try db.execute(sql: "DELETE FROM sync_meta WHERE key LIKE 'pub:%' OR key = 'published_epoch'")
        try db.execute(sql: "VACUUM INTO ?", arguments: [snapshot.path])
    }
    return snapshot
}

/// The way of a database of LIME 6 to the one lime.db of LIME 7. All data are made up. FirstStartAppTest has the same with the app and the
/// keyboard. FirstStartTest.java has the tests for Android. See LIME7.md.
final class FirstStartTest: XCTestCase {
    private let shipped = RepositoryFiles.url("Database/lime.db")
    private let words = "SELECT _id,code,word,score,basescore FROM phonetic ORDER BY _id"
    private let learned = "SELECT context,word,userscore FROM ngram WHERE userscore<>0"
    private let steps = ["code3r", "learning", "model"]

    private struct Stop: Error {}

    private var root: URL!
    /// The folder with the live file
    private var folder: URL!
    private var oldSupplied: URL?
    private var lime: URL { folder.appendingPathComponent("lime.db") }
    private var supplied: URL { root.appendingPathComponent("supplied.db") }

    /// lime.db of a user of LIME 6.1.38
    override func setUpWithError() throws {
        waitForFirstStarts()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("first-start-𠮷-\(UUID().uuidString)")
        folder = root.appendingPathComponent("live")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: shipped, to: lime)
        try makeSuppliedDatabase(supplied)
        oldSupplied = SuppliedDatabase.url
        SuppliedDatabase.url = supplied
        XCTAssertEqual(SuppliedDatabase.modelVersion, 1)
        try change { db in
            let rows: [(String, String?, String?, Int)] = [
                ("ru3", "su", "你", 4), // The user changed the code from su3 to ru3.
                ("su3cl3", nil, "你好", 3), ("ru4u;", "", "𠮷野家", 2), // As after some imports
                ("cl3", "cl", "好", 0), ("3", nil, "ˇ", 0), ("x", "x", nil, 0)]
            for (code, toneless, word, score) in rows {
                try db.execute(sql: "INSERT INTO phonetic(code,code3r,word,score,basescore) VALUES(?,?,?,?,0)",
                               arguments: [code, toneless, word, score])
            }
            try db.execute(sql: "INSERT INTO related(pword,cword,score,basescore) VALUES('你好','世界',5,0),('萊','姆',0,0)")
            try db.execute(sql: "UPDATE related SET score=6 WHERE pword='咖' AND cword='啡館'")
        }
    }

    override func tearDownWithError() throws {
        waitForFirstStarts()
        SuppliedDatabase.url = oldSupplied
        try FileManager.default.removeItem(at: root)
    }

    func testBringsAllDataIntoTheSameFile() throws {
        let before = try [rows(words), otherTables()]
        XCTAssertTrue(try isNeeded())
        XCTAssertTrue(try start())

        try assertComplete()
        XCTAssertEqual(try rows(words), before[0], "the rows of the tables stay")
        let others = try otherTables(), new = others.filter { !before[1].contains($0) }
        XCTAssertEqual(others.filter(before[1].contains), before[1], "the other tables stay")
        XCTAssertTrue(new.allSatisfy { $0.hasSuffix("[\"0\"]") }, "lime-core adds only empty tables: \(new)")
        XCTAssertEqual(try rows("SELECT basescore FROM ngram WHERE context='' AND word='你'"), ["-2.2"], "the model")
        XCTAssertEqual(try rows("SELECT value FROM metadata WHERE key='ngram_data'"), ["1"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { !$0.hasPrefix("lime.db") }, [], "no other file")
    }

    /// The language model has them. What the user added, picked or changed stays.
    func testOnlyThePairsOfTheUserStay() throws {
        try change { try $0.execute(sql: "UPDATE related SET basescore=7 WHERE pword='電' AND cword='腦'") }
        let changed = try rows("SELECT pword,cword FROM related WHERE basescore=7 AND pword='電' AND cword='腦'")
        // Typed in 關聯字管理 or imported: without a use, and once with the number of a supplied row.
        try change { try $0.execute(sql: "INSERT INTO related(pword,cword,score,basescore) VALUES('萊姆','輸入法',0,NULL),('電','萊姆',0,233)") }
        XCTAssertTrue(try start())
        XCTAssertEqual(Set(try rows("SELECT pword,cword FROM related WHERE cword<>''")), Set(["你好|世界", "萊|姆", "咖|啡館", "萊姆|輸入法", "電|萊姆"] + changed))
    }

    /// Also with the present model: new words come, a count of the user stays, and no word comes two times. An empty table gets them again.
    func testTheEnglishWordsComeWithoutANewModel() throws {
        XCTAssertTrue(try start())
        let queue = try DatabaseQueue(path: supplied.path)
        try queue.write { db in
            try db.execute(sql: "INSERT INTO dictionary(word,basescore,score) VALUES('he',20,0),('hello',10,0)")
            try db.execute(sql: "INSERT OR REPLACE INTO metadata(key,value) VALUES('words_data','1')")
        }
        try queue.close()
        SuppliedDatabase.url = supplied
        try change { try $0.execute(sql: "INSERT INTO dictionary(word,basescore,score) VALUES('he',1,3),('mine',0,2)") }
        XCTAssertFalse(try isNeeded())
        for _ in 0..<2 {
            XCTAssertTrue(try needsWords())
            XCTAssertTrue(try start())
            XCTAssertFalse(try needsWords())
            XCTAssertEqual(try rows("SELECT count(*) FROM dictionary WHERE word IN ('he','hello')"), ["2"])
            XCTAssertEqual(try rows("SELECT count(*) FROM dictionary WHERE word='he' AND basescore=20"), ["1"])
            XCTAssertFalse(try isNeeded())
            try change { try $0.execute(sql: "DELETE FROM dictionary") }
        }
    }

    private func needsWords() throws -> Bool {
        let queue = try DatabaseQueue(path: lime.path)
        defer { try? queue.close() }
        return try queue.read(FirstStart.needsWords)
    }

    func testASecondRunChangesNothing() throws {
        XCTAssertTrue(try start())
        let before = try everything()
        XCTAssertFalse(try isNeeded())
        XCTAssertTrue(try start())
        XCTAssertEqual(try everything(), before)
    }

    /// The mark is in the database, so nobody has to remember it at a restore.
    func testARestoredBackupOfLime6NeedsItAgain() throws {
        let backup = root.appendingPathComponent("backup.db")
        try FileManager.default.copyItem(at: lime, to: backup)
        XCTAssertTrue(try start())
        XCTAssertFalse(try isNeeded())
        for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: lime.path + suffix) }
        try FileManager.default.moveItem(at: backup, to: lime)
        XCTAssertTrue(try isNeeded())
        XCTAssertTrue(try start())
        try assertComplete()
    }

    /// The user types with the tables and the learned words, while the model is not there yet.
    func testTheSearchIsPossibleBeforeTheModel() throws {
        var possible: [String: Bool] = [:], models: [String: [String]] = [:]
        // 你好 has no toneless code here, as after some imports. lime-core finds it after the first step, which is quick.
        XCTAssertEqual(try FirstStartSearch.words(lime, "cl3").first, "好", "a file of LIME 6")
        func look(_ step: String) throws {
            try change { possible[step] = try FirstStart.canSearch($0) }
            XCTAssertEqual(try FirstStartSearch.words(lime, step == "before" ? "cl3" : "su3cl3").first, step == "before" ? "好" : "你好", step)
            if possible[step] == true { models[step] = try rows("SELECT word FROM ngram WHERE basescore IS NOT NULL LIMIT 1") }
        }
        try look("before")
        XCTAssertTrue(try start(step: look))
        XCTAssertEqual(possible, ["before": false, "code3r": false, "learning": true, "model": true])
        XCTAssertEqual(models["learning"], [], "no model yet")
        XCTAssertEqual(models["model"]?.count, 1)
        // A new model: the search goes on during all of the work. An import: only after the quick parts.
        try makeSuppliedDatabase(supplied, words: [("", "你", -3.5)], version: 2)
        SuppliedDatabase.url = supplied
        XCTAssertTrue(try start(step: look))
        XCTAssertEqual(possible["code3r"], true)
        try change { try FirstStart.runAgain(in: $0) }
        XCTAssertTrue(try start(step: look))
        XCTAssertEqual(possible, ["before": false, "code3r": false, "learning": true, "model": true])
    }

    /// All of about 100,000 rows are without a toneless code, as after some imports. The search with a tone finds them after the first step.
    func testALargeTableWithoutTonelessCodesIsFoundAfterTheFirstStep() throws {
        var codes: [String] = []
        for first in "1qaz2wsxedcrfv5tgbyhn" {
            for middle in ["", "u", "j", "m"] {
                for last in ["", "8", "i", "k", ",", "9", "o", "l", ".", "0", "p", ";", "/", "-"] where middle + last != "" {
                    codes += ["", "6", "3", "4", "7"].map { "\(first)\(middle)\(last)\($0)" }
                }
            }
        }
        let count = 100_000
        func word(_ number: Int) -> String { String(UnicodeScalar(UInt32(0x4E00 + number % 20_000))!) }
        try change { db in
            let insert = try db.makeStatement(sql: "INSERT INTO phonetic(code,code3r,word,score,basescore) VALUES(?,NULL,?,0,0)")
            for number in 0..<count { try insert.execute(arguments: [codes[number % codes.count], word(number)]) }
            // Without the usual code of 你, 你好 is against the readings of the table, and lime-core puts it last.
            try insert.execute(arguments: ["su3", "你"])
        }
        let begin = Date()
        var time: TimeInterval?
        XCTAssertTrue(try start { step in
            guard step == "code3r" else { return }
            time = Date().timeIntervalSince(begin)
            for code in ["su3", "5j/4", "vu6"] {
                let expected = Set(stride(from: try XCTUnwrap(codes.firstIndex(of: code)), to: count, by: codes.count).map(word))
                XCTAssertGreaterThan(expected.count, 10)
                XCTAssertEqual(expected.subtracting(try FirstStartSearch.words(self.lime, code)), [], code)
            }
            XCTAssertEqual(try FirstStartSearch.words(self.lime, "su3cl3").first, "你好")
        })
        print(String(format: "MEASURED: the first step with %d rows without a toneless code: %.0f ms", count, try XCTUnwrap(time) * 1000))
        XCTAssertEqual(try rows("SELECT count(*) FROM phonetic WHERE word IS NOT NULL AND code3r IS NULL"), ["0"])
        XCTAssertLessThan(try XCTUnwrap(time), 30)
    }

    /// The keyboard stays open during the work, so its connection saw the database of LIME 6, without `ngram`.
    func testAnOpenConnectionSeesTheEndOfTheWork() throws {
        let open = try ReplaceableDatabaseQueue { try DatabaseQueue(path: self.lime.path) }
        defer { try? open.close() }
        func look() throws -> [Bool] { try open.read { db in [try FirstStart.canSearch(db), try FirstStart.isNeeded(db)] } }
        XCTAssertEqual(try look(), [false, true])
        XCTAssertEqual(try open.readNow(within: 5, FirstStart.canSearch), false)
        XCTAssertTrue(try start())
        XCTAssertEqual(try look(), [true, false])
        XCTAssertEqual(try open.readNow(within: 5, FirstStart.canSearch), true)
        XCTAssertEqual(try open.write { try FirstStart.canSearch($0) }, true)
    }

    func testAfterAStopAtEachStepTheNextStartGoesOn() throws {
        for place in steps {
            for isStop in [true, false] {
                let stop = FirstStart.Stop()
                XCTAssertThrowsError(try start(stop: stop) { step in
                    guard step == place else { return }
                    if isStop { stop.set() } else { throw Stop() }
                }, place)
                XCTAssertTrue(try isNeeded(), place)
                XCTAssertEqual(try rows("SELECT score FROM phonetic WHERE word='你好'"), ["3"], place)
                XCTAssertFalse(FirstStart.isPaused(live: lime), "a stop is no fault of the data")
            }
        }
        XCTAssertTrue(try start())
        try assertComplete()
    }

    /// LIME stays in use during the work. The last one comes after the learned words are in ngram, and is still in the table.
    func testNothingIsLostIfTheUserLearnsDuringTheWork() throws {
        var uses = 0
        XCTAssertTrue(try start { _ in
            uses += 1
            try self.change { try $0.execute(sql: "UPDATE phonetic SET score=? WHERE word='你好'", arguments: [3 + uses]) }
        })
        XCTAssertEqual(uses, steps.count)
        XCTAssertEqual(try rows("SELECT score FROM phonetic WHERE word='你好'"), ["\(3 + uses)"])
        try change { try FirstStart.runAgain(in: $0) }
        XCTAssertTrue(try start())
        try assertComplete(uses: uses)
    }

    func testAnImportDuringTheWorkStartsItAgain() throws {
        var isFirst = true
        XCTAssertTrue(try start { step in
            guard step == "learning", isFirst else { return }
            isFirst = false
            try self.change { db in
                try db.execute(sql: "INSERT INTO phonetic(code,code3r,word,score,basescore) VALUES('5j/ jp6','wrong','中文',2,0)")
                try FirstStart.runAgain(in: db)
            }
        })
        XCTAssertFalse(try isNeeded())
        XCTAssertEqual(try rows("SELECT code3r FROM phonetic WHERE word='中文'"), ["5j/jp"])
        XCTAssertTrue(try rows(learned).contains("|中文|2"))
        // An import that comes each time: later.
        XCTAssertFalse(try start { step in
            if step == "learning" { try self.change { try FirstStart.runAgain(in: $0) } }
        })
        XCTAssertTrue(try isNeeded())
    }

    func testWordsOfAnImportAndLaterPicksArriveToo() throws {
        XCTAssertTrue(try start())
        for i in 0..<2 {
            try change { db in
                try db.execute(sql: "UPDATE phonetic SET score=9 WHERE word='你好'") // picked with the present search
                try db.execute(sql: "UPDATE phonetic SET score=1 WHERE word='𠮷野家'") // an older table
                if i == 0 {
                    try db.execute(sql: "INSERT INTO phonetic(code,code3r,word,score,basescore) VALUES('5j/','5j/','中文',2,0),('wu0','wu0','天天',5,0)")
                    // removed by the user
                    try db.execute(sql: "INSERT INTO ngram(context,word,userscore,customorder) VALUES('@','天天',0,-2)")
                }
                try FirstStart.runAgain(in: db)
            }
            XCTAssertTrue(try isNeeded())
            XCTAssertTrue(try start())
            let learned = try rows(learned)
            XCTAssertTrue(Set(learned).isSuperset(of: ["|你好|9", "|𠮷野家|2", "|中文|2", "你好|世界|5", "咖|啡館|6"]), "\(learned)")
            XCTAssertFalse(learned.contains { $0.hasPrefix("|天天|") }, "\(learned)")
        }
    }

    /// A later LIME brings a new model. What the user learned stays.
    func testANewModelKeepsTheLearning() throws {
        XCTAssertTrue(try start())
        try makeSuppliedDatabase(supplied, words: [("", "你", -3.5), ("", "你好", -4)], version: 2)
        SuppliedDatabase.url = supplied
        XCTAssertEqual(SuppliedDatabase.modelVersion, 2)
        XCTAssertTrue(try isNeeded())
        XCTAssertTrue(try start())
        try assertComplete()
        XCTAssertEqual(try rows("SELECT word,basescore FROM ngram WHERE basescore IS NOT NULL ORDER BY word"), ["你|-3.5", "你好|-4.0"])
    }

    /// LIME tries it again only after a day, or after an import or a restore.
    func testAnErrorOfTheDataPausesTheWork() throws {
        XCTAssertTrue(try start())
        try change { db in
            try FirstStart.runAgain(in: db)
            try db.execute(sql: "DROP TABLE ngram; CREATE TABLE ngram(x)")
        }
        XCTAssertThrowsError(try start()) { XCTAssertTrue($0 is LimeCore.Failure, "\($0)") }
        XCTAssertTrue(FirstStart.isPaused(live: lime))
        XCTAssertTrue(try isNeeded())
        try change { try FirstStart.runAgain(in: $0) }
        XCTAssertFalse(FirstStart.isPaused(live: lime))
    }

    /// A build without the language model. LIME works as LIME 6.
    func testWithoutAModelNothingHappens() throws {
        let before = try everything()
        SuppliedDatabase.url = shipped
        XCTAssertFalse(SuppliedDatabase.hasModel)
        XCTAssertFalse(try start())
        XCTAssertEqual(try everything(), before)
        XCTAssertEqual(try rows("SELECT name FROM sqlite_master WHERE name IN('ngram','metadata')"), [])
    }

    // MARK: Helpers

    /// The list of a new session, as the keyboard opens it
    private enum FirstStartSearch {
        static func words(_ file: URL, _ keys: String) throws -> [String] {
            let database = try ReplaceableDatabaseQueue { try DatabaseQueue(path: file.path) }
            defer { try? database.close() }
            let search = LdSearch(database, isOnHold: { false })
            defer { search.close() }
            let options = LdSearch.Options(table: "phonetic", keyboard: .standard, build: true, sort: true, unfinished: true)
            return search.search(keys, options, turn: search.newSearch(keys), most: 0)?.map(\.text) ?? []
        }
    }

    private func start(stop: FirstStart.Stop = FirstStart.Stop(), step: (String) throws -> Void = { _ in }) throws -> Bool {
        try FirstStart.run(live: lime, stop: stop, step: step)
    }

    /// - Parameter uses: the number of uses of 你好 after `setUpWithError`
    private func assertComplete(uses: Int = 0, line: UInt = #line) throws {
        XCTAssertFalse(try isNeeded(), line: line)
        for (toneless, found) in [("ru", ["你"]), ("su", []), ("sucl", ["你好"]), ("ruu;", ["𠮷野家"]), ("cl", ["好"])] {
            XCTAssertEqual(try rows("SELECT word FROM phonetic WHERE code3r='\(toneless)'"), found, toneless, line: line)
        }
        XCTAssertEqual(Set(try rows(learned)), ["|你好|\(3 + uses)", "|𠮷野家|2", "你好|世界|5", "咖|啡館|6",
                                                "@#phonetic/ru3|你|4", "@#phonetic/su3cl3|你好|\(3 + uses)", "@#phonetic/ru4u;|𠮷野家|2"], line: line)
        XCTAssertEqual(try rows("PRAGMA quick_check"), ["ok"], line: line)
    }

    private func isNeeded() throws -> Bool {
        let queue = try DatabaseQueue(path: lime.path)
        defer { try? queue.close() }
        return try queue.read(FirstStart.isNeeded)
    }

    /// LIME uses the mode WAL.
    private func change(_ work: (Database) throws -> Void) throws {
        let queue = try DatabaseQueue(path: lime.path)
        try queue.writeWithoutTransaction { XCTAssertEqual(try String.fetchOne($0, sql: "PRAGMA journal_mode=WAL"), "wal") }
        try queue.write(work)
        try queue.close()
    }

    /// All that a user can lose
    private func everything() throws -> [String] {
        let ngram = try rows("SELECT name FROM sqlite_master WHERE name='ngram'").isEmpty ? [] : rows("SELECT * FROM ngram")
        return try rows("SELECT _id,code,code3r,word,score,basescore FROM phonetic ORDER BY _id")
            + rows("SELECT _id,pword,cword,score,basescore FROM related ORDER BY _id") + ngram + otherTables()
    }

    private func otherTables() throws -> [String] {
        try rows("""
            SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' AND name NOT LIKE 'emoji_fts%'
                AND name NOT IN ('phonetic','related','ngram','metadata','lime_core','phrase_time','pair_decision') ORDER BY name
            """).map { "\($0)\(try rows("SELECT count(*) FROM [\($0)]"))" }
    }

    private func rows(_ query: String) throws -> [String] {
        let queue = try DatabaseQueue(path: lime.path)
        defer { try? queue.close() }
        return try queue.read { db in
            try Row.fetchAll(db, sql: query).map { row in
                row.databaseValues.map { value in String.fromDatabaseValue(value) ?? "\(value)" }.joined(separator: "|")
            }
        }
    }
}
