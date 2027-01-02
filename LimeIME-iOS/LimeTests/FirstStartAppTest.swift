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

import CryptoKit
import GRDB
import SQLite3
import XCTest
import ZIPFoundation
@testable import LimeIME

/// The first start of LIME 7 with the real functions of the app and of the keyboard, and the learned words that go between the two. All data
/// are made up. FirstStartAppTest.java has the tests for Android. See LIME7.md.
///
/// There is a language model only inside `withModel`. Otherwise the app would do the work in the background.
final class FirstStartAppTest: XCTestCase {
    // The test target compiles Shared as well. Without these names the tests would mix two copies.
    private typealias DBServer = LimeIME.DBServer
    private typealias LimeDB = LimeIME.LimeDB
    private typealias FirstStart = LimeIME.FirstStart
    private typealias LimeLearn = LimeIME.LimeLearn
    private typealias SuppliedDatabase = LimeIME.SuppliedDatabase
    private typealias TableSyncEngine = LimeIME.TableSyncEngine

    private let shipped = RepositoryFiles.url("Database/lime.db")
    private let learnedAtStart: Set = ["|你好|3", "你好|世界|5", "咖|啡館|6", "@#phonetic/ru3|你|4", "@#phonetic/su3cl3|你好|3"]

    private var root: URL!
    private var coldDir: URL!
    private var hotDir: URL!
    private var app: DBServer!
    private var oldSupplied: URL?
    private var supplied: URL { root.appendingPathComponent("supplied.db") }
    private var cold: URL { coldDir.appendingPathComponent("lime.db") }
    private var hot: URL { hotDir.appendingPathComponent("lime.db") }

    // MARK: Set up

    override func setUpWithError() throws {
        waitForFirstStarts()
        oldSupplied = SuppliedDatabase.url
        SuppliedDatabase.url = shipped
        root = FileManager.default.temporaryDirectory.appendingPathComponent("first-start-app-\(UUID().uuidString)")
        coldDir = root.appendingPathComponent("app-group")
        hotDir = root.appendingPathComponent("hot")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try makeSuppliedDatabase(supplied, words: [("", "你", -2.2), ("", "好", -2.5)])
        app = try makeServer(in: coldDir)
        try execute("""
            INSERT INTO phonetic(code,code3r,word,score,basescore) VALUES('ru3','su','你',4,0),('su3cl3',NULL,'你好',3,0);
            INSERT INTO related(pword,cword,score,basescore) VALUES('你好','世界',5,0),('萊','姆',0,0);
            UPDATE related SET score=6 WHERE pword='咖' AND cword='啡館';
            """, in: cold)
    }

    override func tearDownWithError() throws {
        waitForFirstStarts()
        SuppliedDatabase.url = oldSupplied
        app = nil
        try FileManager.default.removeItem(at: root)
    }

    // MARK: The app

    func testTheAppStartsItByItself() throws {
        try withModel {
            try app.publishPendingEditorChanges()
            // It publishes at the end, so that the keyboard takes the learned rows at once.
            let generation = try generation(), end = Date().addingTimeInterval(120)
            while try needed(app) || self.generation() == generation, Date() < end { Thread.sleep(forTimeInterval: 0.2) }
            XCTAssertGreaterThan(try self.generation(), generation)
            XCTAssertFalse(try needed(app), "nobody else does it")
            XCTAssertEqual(try learned(cold), learnedAtStart)
        }
    }

    func testAllThatTheUserLearnsDuringTheWorkIsThere() throws {
        let datasource = try datasource(app)
        let words = (0..<200).map { String(UnicodeScalar(0x4E00 + $0)!) + "好" }
        let done = expectation(description: "the user has learned all")
        DispatchQueue.global().async {
            for word in words {
                datasource.addOrUpdateMappingRecord("phonetic", "su3cl3", word, 1)
                _ = datasource.addOrUpdateRelatedPhraseRecord(word, "世界")
                Thread.sleep(forTimeInterval: 0.01)
            }
            done.fulfill()
        }
        try withModel {
            try complete(app)
            try execute("DELETE FROM metadata WHERE key='lime_first_start'", in: cold)
            _ = try app.runFirstStart()
            wait(for: [done], timeout: 60)
        }
        try finish(app)
        datasource.finishLdWriting()

        let found = Set(try rows(cold, "SELECT word FROM phonetic WHERE score>0"))
        XCTAssertEqual(words.filter { !found.contains($0) }, [])
        let pairs = Set(try rows(cold, "SELECT context FROM ngram WHERE word='世界' AND userscore>0"))
        XCTAssertEqual(words.filter { !pairs.contains($0) }, [])
    }

    /// The keyboard learns a pair while the first start ends: the question where the pair goes is older than the write.
    func testAPairThatTheUserLearnsAsTheFirstStartEndsIsThere() throws {
        let datasource = try datasource(app), server: DBServer = app
        try withModel {
            var isDone = false
            datasource._beforePairWriteForTesting = { do { isDone = try server.runFirstStart() } catch { XCTFail("\(error)") } }
            defer { datasource._beforePairWriteForTesting = nil }
            _ = datasource.addOrUpdateRelatedPhraseRecord("晚間", "世界")
            XCTAssertTrue(isDone, "the first start ran between the question and the write")
            datasource.finishLdWriting()
        }
        XCTAssertEqual(try rows(cold, "SELECT context FROM ngram WHERE context='晚間' AND word='世界' AND userscore>0"), ["晚間"])
    }

    /// Another writer keeps the database longer than the write waits. The pair waits, and is written after it.
    func testAPairIsKeptWhileAnotherWriterHasTheDatabase() throws {
        let datasource = try datasource(app)
        var other: OpaquePointer?
        XCTAssertEqual(sqlite3_open(cold.path, &other), SQLITE_OK)
        defer { sqlite3_close(other) }
        var busy = 0
        datasource._beforePairWriteForTesting = { XCTAssertEqual(sqlite3_exec(other, "BEGIN IMMEDIATE", nil, nil, nil), SQLITE_OK) }
        datasource._whenPairWriteIsBusyForTesting = {
            busy += 1
            if busy == 1 { XCTAssertEqual(sqlite3_exec(other, "ROLLBACK", nil, nil, nil), SQLITE_OK) }
        }
        defer {
            datasource._beforePairWriteForTesting = nil
            datasource._whenPairWriteIsBusyForTesting = nil
        }
        XCTAssertEqual(datasource.addOrUpdateRelatedPhraseRecord("晚間", "世界"), 1)
        XCTAssertEqual(sqlite3_get_autocommit(other), 1, "the write waited for the other writer")
        XCTAssertEqual(try score("晚間", "世界", in: cold), ["1"])
    }

    /// The user picks a next word while the first start ends. Its count is not written into `related` after lime-core read it.
    func testAPickedPairIsNotRaisedInRelatedWhenTheFirstStartEnds() throws {
        let datasource = try datasource(app), server: DBServer = app
        let picked = try XCTUnwrap(datasource.getRelatedPhraseList("你好", getAllRecords: false).first { $0.word == "世界" })
        var after: [String] = []
        try withModel {
            datasource._beforePairWriteForTesting = {
                do {
                    XCTAssertTrue(try server.runFirstStart())
                    after = try self.score("你好", "世界", in: self.cold)
                } catch { XCTFail("\(error)") }
            }
            defer { datasource._beforePairWriteForTesting = nil }
            try datasource.raisePickedPair(picked)
        }
        XCTAssertEqual(after.count, 1)
        XCTAssertEqual(try score("你好", "世界", in: cold), after)
    }

    /// The user deletes a pair in the app while the first start ends.
    func testAPairThatTheUserDeletesAsTheFirstStartEndsStaysAway() throws {
        let datasource = try datasource(app), server: DBServer = app
        let old = LimeIME.Related(id: 0, parentWord: "你好", childWord: "世界", score: 5, baseScore: 0)
        try withModel {
            var isDone = false
            datasource._beforePairWriteForTesting = { do { isDone = try server.runFirstStart() } catch { XCTFail("\(error)") } }
            defer { datasource._beforePairWriteForTesting = nil }
            _ = try datasource.performEditorMutation(.deleteRelated(id: 0, old: old))
            XCTAssertTrue(isDone)
        }
        XCTAssertFalse(try LimePairs.list(in: cold).contains { $0.first == "你好" && $0.second == "世界" && !$0.isRemoved })
    }

    /// Two keyboards can run at the same time, in two apps. Only one does the work.
    func testASecondKeyboardWaits() throws {
        let keyboard = try makeKeyboard()
        try withModel {
            let other = try LimeIME.ProcessLock(hotDir.appendingPathComponent("first_start.lock"))
            XCTAssertTrue(other.take())
            XCTAssertFalse(try keyboard.runFirstStart())
            XCTAssertTrue(try needed(keyboard))
            other.unlock()
            XCTAssertTrue(try keyboard.runFirstStart())
            XCTAssertFalse(try needed(keyboard))
        }
    }

    // MARK: Restore

    /// The words that came after the backup do not come back, and what was learned before it is there.
    /// A second controller of the same keyboard: its takeover waits until the first start has merged what the user learned.
    func testATakeoverWaitsForTheFirstStart() throws {
        let keyboard = try makeKeyboard(), before = keyboard.contentNumber
        try execute("INSERT INTO phonetic(code,word,score,basescore) VALUES('new','新',0,0)", in: cold)
        try app.markTableChangedAndPublish("phonetic")
        let isOver = DispatchSemaphore(value: 0)
        var steps = 0, result: Result<Bool, Error>?
        try withModel {
            XCTAssertTrue(try keyboard.runFirstStart { step in
                steps += 1
                if step == "code3r" {
                    DispatchQueue.global().async {
                        result = Result { try self.engine(keyboard).scanAndApply(hasFullAccess: false) }
                        isOver.signal()
                    }
                }
                XCTAssertEqual(isOver.wait(timeout: .now() + 1), .timedOut, step)
            })
        }
        XCTAssertGreaterThan(keyboard.contentNumber, before, "every controller loads its settings again")
        XCTAssertEqual(isOver.wait(timeout: .now() + 30), .success)
        XCTAssertGreaterThanOrEqual(steps, 3)
        XCTAssertTrue(try XCTUnwrap(result).get())
        XCTAssertEqual(try rows(hot, "SELECT word FROM phonetic WHERE code='new'"), ["新"])
        XCTAssertEqual(try learned(hot), learnedAtStart)
    }

    func testRestoreOfABackupOfLime6BringsOnlyItsLearning() throws {
        let backup = try zip("lime6.zip", "lime.db", copy(of: cold))
        try execute("INSERT INTO phonetic(code,code3r,word,score,basescore) VALUES('5j/','5j/','中文',2,0)", in: cold)
        try finish(app)
        XCTAssertEqual(try learned(cold), learnedAtStart.union(["|中文|2", "@#phonetic/5j/|中文|2"]))
        try app.restoreDatabase(srcFilePath: backup.path)
        XCTAssertTrue(try needed(app))
        try finish(app)
        XCTAssertEqual(try learned(cold), learnedAtStart)
        XCTAssertEqual(try rows(cold, "SELECT code3r FROM phonetic WHERE word='你'"), ["ru"])
    }

    /// The backup has all in one file, also what waits for the other database. The names for the exchange do not come with it.
    func testRestoreOfABackupOfLime7() throws {
        try finish(app)
        let backup = try zip("lime7.zip", "lime.db", copy(of: cold))
        try withModel { try use("板橋", in: cold) }
        XCTAssertTrue(try learned(cold).contains("|板橋|1"))
        let name = try rows(cold, "SELECT value FROM lime_core WHERE key='learning_name'")
        try app.restoreDatabase(srcFilePath: backup.path)
        XCTAssertFalse(try needed(app), "the mark and the model are in the backup")
        XCTAssertEqual(try learned(cold), learnedAtStart)
        // Only a new name, so the keyboard sees that this is another file, and the state of its learning, which lime-core 0.8.7 keeps.
        XCTAssertEqual(try rows(cold, "SELECT key FROM lime_core WHERE key LIKE 'learning_%' ORDER BY key"), ["learning_name", "learning_state"])
        XCTAssertNotEqual(try rows(cold, "SELECT value FROM lime_core WHERE key='learning_name'"), name)
    }

    /// The common schema has eight tables of the desktop programs. A complete backup of DIME has their rows, also in `im`. LIME keeps them and shows no
    /// new input method, neither in the app nor in the keyboard.
    func testTheTablesOfTheDesktopAreNoInputMethods() throws {
        let tables = LimeDB.desktopTables, all = tables.sorted()
        try finish(app)
        let keyboard = try makeKeyboard()
        try finish(keyboard)
        func present(_ file: URL) throws -> [String] {
            try rows(file, "SELECT name FROM sqlite_master WHERE type='table' AND name IN ('\(tables.joined(separator: "','"))') ORDER BY name")
        }
        for file in [cold, hot] { XCTAssertEqual(try present(file), all, file.path) }
        let names = try app.getAllImConfigs().map(\.tableNick).sorted()

        try execute(tables.map {
            "INSERT INTO [\($0)](code,word\($0 == "array40" ? "" : ",position")) VALUES('zzq','桌面'\($0 == "array40" ? "" : ",1"));"
                + "INSERT INTO im(code,title,desc,keyboard) VALUES('\($0)','name','桌面','lime'),('\($0)','keyboard','桌面','lime');"
        }.joined(), in: cold)
        let backup = try zip("dime.zip", "lime.db", copy(of: cold))
        try app.restoreDatabase(srcFilePath: backup.path)
        try finish(app)
        try withModel {
            try app.publishColdSnapshot()
            for _ in 0..<2 { try engine(keyboard).scanAndApply(hasFullAccess: true) }
        }
        try finish(keyboard)
        for table in tables { XCTAssertEqual(try rows(cold, "SELECT word FROM [\(table)]"), ["桌面"], table) }
        XCTAssertEqual(try present(hot), all)
        for (server, place) in [(app!, "app"), (keyboard, "keyboard")] {
            let datasource = try datasource(server)
            XCTAssertEqual(try server.getAllImConfigs().map(\.tableNick).sorted(), names, place)
            XCTAssertEqual(datasource.getImConfigList(nil, nil).filter { tables.contains($0.code) }.count, 0, place)
            XCTAssertEqual(datasource.getImConfigList(nil, "keyboard").filter { tables.contains($0.code) }.count, 0, place)
            for table in tables { XCTAssertFalse(datasource.isValidTableName(table), table) } // no target of an import and no table of the editor
            datasource.setTableName("phonetic")
            XCTAssertFalse((datasource.searchLd("zzq", build: false, turn: 0) ?? []).contains { $0.word == "桌面" }, place)
        }
        let second = try zip("again.zip", "lime.db", copy(of: cold))
        try app.restoreDatabase(srcFilePath: second.path)
        for table in tables { XCTAssertEqual(try rows(cold, "SELECT word FROM [\(table)]"), ["桌面"], "a second backup, \(table)") }
    }

    func testARefusedRestoreKeepsBothFiles() throws {
        try finish(app)
        let bad = try zip("bad.zip", "lime.db", Data(repeating: 7, count: 20_000))
        XCTAssertThrowsError(try app.restoreDatabase(srcFilePath: bad.path))
        XCTAssertFalse(try needed(app))
        XCTAssertEqual(try learned(cold), learnedAtStart)
    }

    // MARK: Import

    /// A text file can have the scores of another phone, and any table can have them.
    func testATextImportOfAnyTableNeedsItAgain() throws {
        for table in ["phonetic", "custom"] {
            try finish(app)
            let text = root.appendingPathComponent("\(table).txt")
            try Data("su3cl3|新好|0|7\n".utf8).write(to: text)
            try datasource(app).importTxtFile(at: text.path, tableName: table)
            XCTAssertTrue(try needed(app), table)
        }
    }

    /// The refused file changes nothing, so the search of lime-core goes on without another first start.
    func testATextThatIsNotUTF8NeedsNoOtherFirstStart() throws {
        try finish(app)
        let query = "SELECT code||word||score FROM phonetic ORDER BY _id", before = try rows(cold, query)
        XCTAssertFalse(before.isEmpty)
        for table in ["phonetic", "related"] {
            let text = root.appendingPathComponent("\(table).txt")
            try (Data("su3|".utf8) + [0xA7, 0x41] + Data("|0|7\n".utf8)).write(to: text) // 你 in Big5
            XCTAssertThrowsError(try datasource(app).importTxtFile(at: text.path, tableName: table), table)
            XCTAssertFalse(try needed(app), table)
            XCTAssertEqual(try rows(cold, query), before)
        }
    }

    /// The page of the related words was open before the numbers of the pairs changed.
    func testAnOpenPageChangesOnlyItsOwnPair() throws {
        let id = try XCTUnwrap(Int64(rows(cold, "SELECT _id FROM related WHERE pword='你好' AND cword='世界'")[0]))
        let old = LimeIME.Related(id: id, parentWord: "你好", childWord: "世界", score: 5, baseScore: 0)
        try execute("""
            UPDATE related SET _id=1000000 WHERE _id=\(id);
            UPDATE related SET _id=\(id) WHERE pword='咖' AND cword='啡館';
            """, in: cold)

        _ = try app.performEditorMutation(.updateRelated(id: id, old: old, parentWord: "你好", childWord: "地球"))
        XCTAssertEqual(try score("咖", "啡館", in: cold), ["6"])
        XCTAssertEqual(try score("你好", "地球", in: cold), ["5"])
        XCTAssertThrowsError(try app.performEditorMutation(.deleteRelated(id: id, old: old)), "the pair is not there any more")
        XCTAssertEqual(try score("咖", "啡館", in: cold), ["6"])
    }

    /// The button that empties the page of the related words is no deletion: LIME can learn the pairs again.
    func testAnEmptiedListCanBeLearnedAgain() throws {
        let keyboard = try makeKeyboard()
        try finish(app)
        try finish(keyboard)
        try withModel {
            func sync() throws {
                try app.publishColdSnapshot()
                for _ in 0..<2 { try engine(keyboard).scanAndApply(hasFullAccess: true) }
            }
            _ = try app.performEditorMutation(.deleteRelated(id: 0, old: LimeIME.Related(id: 0, parentWord: "咖", childWord: "啡館", score: 0, baseScore: 0)))
            try sync()
            _ = try app.performEditorMutation(.clearTable("related"))
            try sync()
            for file in [cold, hot] {
                XCTAssertEqual(try learned(file).filter { !$0.hasPrefix("|") && !$0.hasPrefix("咖|") }.sorted(), ["@#phonetic/ru3|你|4", "@#phonetic/su3cl3|你好|3"],
                               "the order of the lists stays: \(file.path)")
                XCTAssertTrue(try learned(file).contains("|你好|3"), "the phrases stay: \(file.path)")
                XCTAssertEqual(try rows(file, "SELECT first||second FROM pair_decision WHERE removed=1"), ["咖啡館"], "only what the user deleted: \(file.path)")
            }

            XCTAssertEqual(try datasource(keyboard).addOrUpdateRelatedPhraseRecord("你好", "世界"), 1, "the count starts again")
            try sync()
            for file in [cold, hot] { XCTAssertTrue(try learned(file).contains("你好|世界|1"), file.path) }
        }
    }

    /// The backup comes from the keyboard, so it needs the deleted pairs of the app too.
    func testTheKeyboardGetsTheDeletedPairs() throws {
        let keyboard = try makeKeyboard()
        SuppliedDatabase.url = supplied
        defer { SuppliedDatabase.url = shipped }
        let removed = "SELECT first||second FROM pair_decision WHERE removed=1 ORDER BY 1"
        func sync() throws {
            try app.publishColdSnapshot()
            try engine(keyboard).scanAndApply(hasFullAccess: false)
        }
        try complete(app)
        try complete(keyboard)
        for (first, second) in [("你好", "世界"), ("咖", "啡館")] {
            _ = try app.performEditorMutation(.deleteRelated(id: 0, old: LimeIME.Related(id: 0, parentWord: first, childWord: second, score: 0, baseScore: 0)))
        }
        XCTAssertEqual(try rows(cold, removed), ["你好世界", "咖啡館"])
        try sync()
        XCTAssertEqual(try rows(hot, removed), ["你好世界", "咖啡館"])
        let times = "SELECT CAST(time AS TEXT) FROM pair_decision WHERE removed=1 ORDER BY first"
        XCTAssertEqual(try rows(hot, times), try rows(cold, times))

        // In the same second as the deletion. The later decision wins.
        _ = try app.performEditorMutation(.addRelated(parentWord: "咖", childWord: "啡館"))
        try sync()
        XCTAssertEqual(try rows(hot, removed), ["你好世界"])

        // A new table of related words replaces the rows, and not the deletions.
        try app.importDbRelated(sourcedb: relatedFile("INSERT INTO related(pword,cword,score,basescore) VALUES('甲','乙',0,100)"))
        try complete(app)
        try sync()
        for file in [cold, hot] { XCTAssertEqual(try rows(file, removed), ["你好世界"], file.path) }
    }

    func testAnImportedTableGetsRightTonelessCodesInAppAndKeyboard() throws {
        let keyboard = try makeKeyboard()
        try finish(app)
        try finish(keyboard)

        try importPhonetic()
        XCTAssertTrue(try needed(app))
        try finish(app)
        try engine(keyboard).scanAndApply(hasFullAccess: false)
        XCTAssertTrue(try needed(keyboard))
        try finish(keyboard)

        for file in [cold, hot] {
            XCTAssertEqual(try rows(file, "SELECT code3r FROM phonetic WHERE word='新好'"), ["sucl"], file.path)
        }
    }

    // MARK: The keyboard has learning that the app cannot know

    func testLearningThatWaitsInTheKeyboardSurvivesTheFirstStartOfTheApp() throws {
        try keyboardLearnsWithoutFullAccess(appIsFirst: true)
    }

    func testLearningThatWaitsInTheKeyboardSurvivesItsOwnFirstStart() throws {
        try keyboardLearnsWithoutFullAccess(appIsFirst: false)
    }

    private func keyboardLearnsWithoutFullAccess(appIsFirst: Bool) throws {
        let keyboard = try makeKeyboard()
        let datasource = try datasource(keyboard)
        datasource.addOrUpdateMappingRecord("custom", "hot", "熱門", 8)
        _ = datasource.addOrUpdateRelatedPhraseRecord("丙", "丁")
        _ = datasource.addOrUpdateRelatedPhraseRecord("咖", "啡館")
        XCTAssertEqual(try engine(keyboard).pendingLearningCount(), 3)

        if !appIsFirst { try finish(keyboard) }
        try finish(app)
        try app.publishPendingEditorChanges()
        // Between the first start of the app and the arrival of its new table
        _ = datasource.addOrUpdateRelatedPhraseRecord("戊", "己")
        try engine(keyboard).scanAndApply(hasFullAccess: false)
        if appIsFirst { try finish(keyboard) }
        _ = datasource.addOrUpdateRelatedPhraseRecord("庚", "辛")

        XCTAssertEqual(try engine(keyboard).pendingLearningCount(), 5)
        try assertLearningOfKeyboard(in: hot)
        XCTAssertTrue(try learned(hot).isSuperset(of: ["丙|丁|1", "咖|啡館|7"]))
        XCTAssertEqual(try score("丙", "丁", in: cold), [], "the app cannot know it yet")

        // The user switches Full Access on.
        try engine(keyboard).scanAndApply(hasFullAccess: true)
        XCTAssertEqual(try engine(keyboard).pendingLearningCount(), 0)
        for file in [hot, cold] { try assertLearningOfKeyboard(in: file) }
    }

    // MARK: The learned rows of ngram, between the two lime.db

    /// × and 記住新詞 in the keyboard come to the app, and a publication of the app does not undo them.
    func testTheAppGetsTheDecisionsOfTheKeyboard() throws {
        let keyboard = try makeKeyboard(), datasource = try datasource(keyboard)
        try finish(app)
        try finish(keyboard)
        try withModel {
            datasource.setTableName("phonetic")
            var pair = LimeIME.Mapping(id: 0, code: "", word: "世界", score: 0, baseScore: 0, recordType: LimeIME.Mapping.RecordType.relatedPhrase, pword: "你好")
            pair.isOfUser = true
            XCTAssertTrue(datasource.removeLearned(pair))
            XCTAssertTrue(datasource.remember([.init(key: "su3", character: "你"), .init(key: "cl4", character: "號")]))
            try app.publishColdSnapshot()
            for _ in 0..<2 { try engine(keyboard).scanAndApply(hasFullAccess: true) }
            for file in [hot, cold] {
                XCTAssertEqual(try rows(file, "SELECT first||second FROM pair_decision WHERE removed=1"), ["你好世界"], file.path)
                XCTAssertTrue(try rows(file, "SELECT word FROM ngram WHERE customorder=-1").contains("你號"), file.path)
            }
        }
    }

    func testTheKeyboardAndTheAppExchangeTheirPhrases() throws {
        let keyboard = try makeKeyboard()
        try finish(app)
        try finish(keyboard)
        try withModel {
            try use("你號", in: hot)
            try app.publishColdSnapshot()
            for _ in 0..<2 { try engine(keyboard).scanAndApply(hasFullAccess: true) }
            XCTAssertTrue(try learned(cold).contains("|你號|1"), "it counts one time")

            try use("板橋", in: cold)
            try engine(keyboard).scanAndApply(hasFullAccess: false)
            XCTAssertTrue(try learned(hot).contains("|板橋|1"), "the keyboard reads the database of the app itself, so it needs no publication")
            try app.publishColdSnapshot()
            for _ in 0..<2 { try engine(keyboard).scanAndApply(hasFullAccess: false) }
            XCTAssertEqual(try learned(hot), learnedAtStart.union(["|你號|1", "|板橋|1"]))
            XCTAssertEqual(try learned(cold), learnedAtStart.union(["|你號|1", "|板橋|1"]))
            XCTAssertEqual(try rows(hot, "SELECT word FROM ngram WHERE basescore IS NOT NULL ORDER BY word"), ["你", "好"], "the model stays")
        }
    }

    /// A pick changes the order in the keyboard and in the app.
    func testTheAppGetsThePicksOfTheKeyboard() throws {
        let keyboard = try makeKeyboard()
        try finish(app)
        try finish(keyboard)
        try withModel {
            try pick("ru3", "你", in: keyboard)
            try app.publishColdSnapshot()
            for _ in 0..<2 { try engine(keyboard).scanAndApply(hasFullAccess: true) }
            for file in [hot, cold] {
                XCTAssertTrue(try learned(file).contains("@#phonetic/ru3|你|5"), file.path)
                XCTAssertEqual(try rows(file, "SELECT score FROM phonetic WHERE word='你' AND code='ru3'"), ["4"], file.path)
            }
        }
    }

    /// The keyboard sends its uses when it closes, so before the user can change the row in the app. Then both files have them at the new code.
    func testAChangedRowTakesThePicksOfTheKeyboardWithIt() throws {
        let keyboard = try makeKeyboard()
        try finish(app)
        try finish(keyboard)
        try withModel {
            try pick("ru3", "你", in: keyboard)
            try engine(keyboard).flushPendingLearning(hasFullAccess: true)
            XCTAssertTrue(try learned(cold).contains("@#phonetic/ru3|你|5"), "the app has the pick")
            let old = try XCTUnwrap(try datasource(app).getRecordList("phonetic", "你", searchByCode: false, 0, 0).first { $0.code == "ru3" })
            _ = try app.performEditorMutation(.updateMapping(table: "phonetic", id: old.id, old: old, code: "ru4", word: "你"))
            XCTAssertFalse(try datasource(app).hasPendingEditorChanges(), "the copy for the keyboard is new already")
            for _ in 0..<2 { try engine(keyboard).scanAndApply(hasFullAccess: true) }
            for file in [hot, cold] {
                XCTAssertTrue(try learned(file).contains("@#phonetic/ru4|你|5"), file.path)
                XCTAssertFalse(try learned(file).contains { $0.hasPrefix("@#phonetic/ru3|你|") }, file.path)
            }
        }
    }

    /// Only a changed record needs its copy at once.
    func testAChangedPairHasItsCopyAtOnce() throws {
        try finish(app)
        try withModel {
            let datasource = try datasource(app)
            _ = try app.performEditorMutation(.addRelated(parentWord: "萊姆", childWord: "汁"))
            XCTAssertTrue(try datasource.hasPendingEditorChanges(), "a new pair waits for the end of the page")
            let old = try XCTUnwrap(datasource.getRelated("萊姆", 0, 0).first { $0.childWord == "汁" })
            _ = try app.performEditorMutation(.updateRelated(id: old.id, old: old, parentWord: "萊姆", childWord: "派"))
            XCTAssertFalse(try datasource.hasPendingEditorChanges())
        }
    }

    /// `lime_learn_take` can wait for another writer. The keyboard calls it only on its queue for the exchange.
    func testTheKeyboardTakesTheLearnedRowsOnItsOwnQueue() throws {
        let source = try String(contentsOf: projectFileURL("LimeKeyboard/KeyboardViewController.swift"), encoding: .utf8)
        let parts = source.components(separatedBy: ".scanAndApply(")
        XCTAssertEqual(parts.count, 2, "one call")
        let start = try XCTUnwrap(parts[0].range(of: "syncQueue.async {", options: .backwards)).upperBound
        let before = parts[0][start...]
        XCTAssertGreaterThan(before.filter { $0 == "{" }.count + 1, before.filter { $0 == "}" }.count, "the call is in the block of the queue")
        XCTAssertFalse(before.contains("DispatchQueue.main"))
        XCTAssertTrue(source.contains("syncQueue = DispatchQueue(label:"))
    }

    // MARK: Changes in the app while uses wait in the keyboard, with and without Full Access

    func testTheWaitingPicksGoToAChangedRow() throws {
        try withAndWithoutFullAccess { keyboard, hasFullAccess in
            for _ in 0..<2 { try pick("ru3", "你", in: keyboard) }
            XCTAssertTrue(try learned(hot).contains("@#phonetic/ru3|你|6"))
            try changeRow("ru3", to: "ru4")
            XCTAssertFalse(try datasource(app).hasPendingEditorChanges(), "the copy for the keyboard is new already")
            for _ in 0..<2 { try engine(keyboard).scanAndApply(hasFullAccess: hasFullAccess) }
            XCTAssertEqual(try picks(hot), ["@#phonetic/ru4|你|6"])
            XCTAssertEqual(try picks(cold), ["@#phonetic/ru4|你|\(hasFullAccess ? 6 : 4)"])
        }
    }

    func testAChangedRowCountsInTheKeyboard() throws {
        try withAndWithoutFullAccess { keyboard, hasFullAccess in
            try changeRow("ru3", to: "ru4")
            try engine(keyboard).scanAndApply(hasFullAccess: hasFullAccess)
            try pick("ru4", "你", in: keyboard)
            // Another change of the same row, while the pick waits
            try changeRow("ru4", to: "ru")
            for _ in 0..<2 { try engine(keyboard).scanAndApply(hasFullAccess: hasFullAccess) }
            try pick("ru", "你", in: keyboard)
            for _ in 0..<2 { try engine(keyboard).scanAndApply(hasFullAccess: hasFullAccess) }
            XCTAssertEqual(try picks(hot), ["@#phonetic/ru|你|6"])
            XCTAssertEqual(try picks(cold), ["@#phonetic/ru|你|\(hasFullAccess ? 6 : 4)"])
            XCTAssertEqual(try rows(hot, "SELECT code FROM phonetic WHERE word='你' AND code LIKE 'ru%'"), ["ru"])
        }
    }

    func testAnEmptiedListOfPairsStaysEmpty() throws {
        try withAndWithoutFullAccess { keyboard, hasFullAccess in
            XCTAssertEqual(try datasource(keyboard).addOrUpdateRelatedPhraseRecord("丙", "丁"), 1)
            XCTAssertEqual(try datasource(keyboard).addOrUpdateRelatedPhraseRecord("你好", "世界"), 6)
            let old = try XCTUnwrap(datasource(app).getRelated("你好", 0, 0).first { $0.childWord == "世界" })
            _ = try app.performEditorMutation(.updateRelated(id: old.id, old: old, parentWord: "你好", childWord: "朋友"))
            _ = try app.performEditorMutation(.clearTable("related"))
            try app.publishColdSnapshot()
            for _ in 0..<2 { try engine(keyboard).scanAndApply(hasFullAccess: hasFullAccess) }
            let others = learnedAtStart.filter { $0.hasPrefix("|") || $0.hasPrefix("@") }
            for file in [cold, hot] {
                XCTAssertEqual(try learned(file), others, file.path)
                XCTAssertEqual(try rows(file, "SELECT first||second||removed FROM pair_decision WHERE first<>'' OR second<>''"), ["你好世界1"],
                               "only the pair that the user replaced, so that it stays away: \(file.path)")
            }
            XCTAssertEqual(try datasource(keyboard).addOrUpdateRelatedPhraseRecord("丙", "丁"), 1, "LIME can learn it again")
            for _ in 0..<2 { try engine(keyboard).scanAndApply(hasFullAccess: hasFullAccess) }
            XCTAssertEqual(try learned(hot), others.union(["丙|丁|1"]))
            XCTAssertEqual(try learned(cold), hasFullAccess ? others.union(["丙|丁|1"]) : others)
        }
    }

    func testARestoreWinsOverAChangedRow() throws {
        try withAndWithoutFullAccess { keyboard, hasFullAccess in
            let backup = try zip("changed-\(hasFullAccess).zip", "lime.db", copy(of: cold))
            try pick("ru3", "你", in: keyboard)
            try changeRow("ru3", to: "ru4")
            try engine(keyboard).scanAndApply(hasFullAccess: hasFullAccess)
            try pick("ru4", "你", in: keyboard)
            try app.restoreDatabase(srcFilePath: backup.path)
            try finish(app)
            try app.publishColdSnapshot()
            for _ in 0..<2 {
                try engine(keyboard).scanAndApply(hasFullAccess: hasFullAccess)
                try finish(keyboard)
            }
            for file in [cold, hot] {
                XCTAssertEqual(try learned(file), learnedAtStart, file.path)
                XCTAssertEqual(try rows(file, "SELECT code FROM phonetic WHERE word='你' AND code LIKE 'ru%'"), ["ru3"], file.path)
            }
            try pick("ru3", "你", in: keyboard)
            try engine(keyboard).scanAndApply(hasFullAccess: hasFullAccess)
            XCTAssertEqual(try picks(hot), ["@#phonetic/ru3|你|5"], "the keyboard learns again")
        }
    }

    /// Runs the work with a new app and a new keyboard each time. Both are ready.
    private func withAndWithoutFullAccess(_ work: (DBServer, Bool) throws -> Void) throws {
        for hasFullAccess in [false, true] {
            if hasFullAccess {
                try tearDownWithError()
                try setUpWithError()
            }
            let keyboard = try makeKeyboard()
            try finish(app)
            try finish(keyboard)
            try XCTContext.runActivity(named: hasFullAccess ? "with Full Access" : "without Full Access") { _ in
                try withModel { try work(keyboard, hasFullAccess) }
            }
        }
    }

    private func changeRow(_ code: String, to newCode: String) throws {
        let old = try XCTUnwrap(try datasource(app).getRecordList("phonetic", "你", searchByCode: false, 0, 0).first { $0.code == code })
        _ = try app.performEditorMutation(.updateMapping(table: "phonetic", id: old.id, old: old, code: newCode, word: "你"))
    }

    /// The counts of the codes of 你
    private func picks(_ file: URL) throws -> [String] { try learned(file).filter { $0.contains("|你|") && $0.hasPrefix("@#phonetic/ru") }.sorted() }

    /// The common table over an older one: both files have the same rows, and the counts stay.
    func testTheKeyboardFollowsAnUpdateOfTheTable() throws {
        let keyboard = try makeKeyboard()
        try finish(app)
        try finish(keyboard)
        try withModel {
            try pick("ru3", "你", in: keyboard)
            try engine(keyboard).flushPendingLearning(hasFullAccess: true)
        }
        let file = shipped.deletingLastPathComponent().appendingPathComponent("lime7/phonetic.limedb")
        try importDatabaseFile(server: app, url: file, tableName: "phonetic", restoreLearning: true)
        try finish(app)
        try withModel {
            for _ in 0..<2 {
                try engine(keyboard).scanAndApply(hasFullAccess: true)
                try finish(keyboard)
            }
        }
        let all = "SELECT code||'|'||word FROM phonetic ORDER BY 1"
        let inApp = try rows(cold, all)
        XCTAssertGreaterThan(inApp.count, 97_925, "the row ru3 你 is of the user")
        XCTAssertTrue(inApp.contains("ru3|你"))
        XCTAssertTrue(try rows(hot, all) == inApp, "the rows of the keyboard")
        for file in [hot, cold] { XCTAssertTrue(try learned(file).contains("@#phonetic/ru3|你|5"), file.path) }
    }

    /// Also a word that the user added and that has no score
    func testAnImportWithTheOldLearningKeepsTheOrder() throws {
        try execute("INSERT INTO phonetic(code,code3r,word,score,basescore) VALUES('su3cl3','sucl','妮好',0,0)", in: cold)
        let keyboard = try makeKeyboard()
        try finish(app)
        try finish(keyboard)
        try withModel { for _ in 0..<5 { try pick("su3cl3", "妮好", in: keyboard) } }
        try importPhonetic(keepLearned: true)
        try finish(app)
        try engine(keyboard).scanAndApply(hasFullAccess: false)
        try finish(keyboard)
        XCTAssertEqual(try rows(hot, "SELECT word FROM phonetic WHERE code='su3cl3' ORDER BY word"), ["你好", "妮好", "新好"])
        XCTAssertTrue(try learned(hot).isSuperset(of: ["@#phonetic/su3cl3|妮好|5", "@#phonetic/su3cl3|你好|3"]))
    }

    /// Also the words that an earlier removal kept in `phonetic_user`, and the uses that still wait in the keyboard. The keyboard gets the table with the first
    /// exchange, and forgets the picks with the next one, because its own first start comes in between. Its copy `phonetic_user` stays for a later import.
    func testAnImportWithoutTheOldLearningHasTheOrderOfTheFile() throws {
        let keyboard = try makeKeyboard()
        try finish(app)
        try finish(keyboard)
        try withModel { try pick("ru3", "你", in: keyboard) }
        XCTAssertFalse(try learned(hot).filter { $0.hasPrefix("@#phonetic/") }.isEmpty)
        for file in [hot, cold] {
            try execute("DROP TABLE IF EXISTS phonetic_user; CREATE TABLE phonetic_user AS SELECT * FROM phonetic; UPDATE phonetic_user SET score=9", in: file)
        }
        try importPhonetic()
        try finish(app)
        try withModel {
            for _ in 0..<2 {
                try engine(keyboard).scanAndApply(hasFullAccess: true)
                try finish(keyboard)
            }
        }
        for file in [hot, cold] { XCTAssertEqual(try learned(file).filter { $0.hasPrefix("@#phonetic/") }, [], file.lastPathComponent + " in " + file.deletingLastPathComponent().lastPathComponent) }
        XCTAssertEqual(try rows(cold, "SELECT name FROM sqlite_master WHERE name='phonetic_user'"), [])
        XCTAssertFalse(try learned(cold).isEmpty, "the phrases and the pairs stay")
    }

    /// The same for a table that the user removes
    func testARemovedTableForgetsItsOrder() throws {
        try finish(app)
        try app.performTableLifecycleMutation(.delete(table: "phonetic", preserveLearning: false, publishImmediately: false))
        XCTAssertEqual(try learned(cold).filter { $0.hasPrefix("@#phonetic/") }, [])
    }

    private func pick(_ code: String, _ word: String, in server: DBServer) throws {
        try datasource(server).learnPick(LimeIME.Mapping(id: 0, code: code, word: word, score: 0, baseScore: 0), tableName: "phonetic", [])
    }

    func testNoExchangeBeforeTheFirstStart() throws {
        let keyboard = try makeKeyboard()
        try finish(keyboard)
        try withModel {
            try use("你號", in: hot)
            try app.publishColdSnapshot()
            try engine(keyboard).scanAndApply(hasFullAccess: true)
            XCTAssertEqual(try learned(cold), [])
            XCTAssertTrue(try learned(hot).contains("|你號|1"))
        }
    }

    /// Also what the keyboard learned before it knows of the restore does not come into the restored database.
    func testTheKeyboardFollowsARestore() throws {
        let backup = try zip("backup.zip", "lime.db", copy(of: cold)), keyboard = try makeKeyboard()
        try finish(app)
        try finish(keyboard)
        for _ in 0..<2 {
            try withModel {
                try use("你號", in: hot)
                try app.publishColdSnapshot()
                try engine(keyboard).scanAndApply(hasFullAccess: true)
                XCTAssertTrue(try learned(cold).contains("|你號|1"))
            }
            try app.restoreDatabase(srcFilePath: backup.path)
            try finish(app)
            try withModel {
                try use("板橋", in: hot)
                _ = try engine(keyboard).flushPendingLearning()
                XCTAssertEqual(try learned(cold), learnedAtStart)
                try app.publishColdSnapshot()
                for _ in 0..<2 { try engine(keyboard).scanAndApply(hasFullAccess: true) }
            }
            try finish(keyboard)
            for file in [cold, hot] { XCTAssertEqual(try learned(file), learnedAtStart, file.path) }
        }
    }

    private func assertLearningOfKeyboard(in file: URL, line: UInt = #line) throws {
        XCTAssertEqual(try rows(file, "SELECT code||word||score FROM custom WHERE word='熱門'"), ["hot熱門8"], file.path, line: line)
        for (first, next, uses) in [("丙", "丁", 1), ("戊", "己", 1), ("庚", "辛", 1), ("咖", "啡館", 7), ("你好", "世界", 5)] {
            XCTAssertEqual(try score(first, next, in: file), ["\(uses)"], "\(first)\(next) in \(file.path)", line: line)
        }
    }

    // MARK: Helpers

    private func makeServer(in folder: URL, tracksHotLearning: Bool = false) throws -> DBServer {
        let lime = folder.appendingPathComponent("lime.db")
        if !FileManager.default.fileExists(atPath: lime.path) {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: shipped, to: lime)
        }
        let server = DBServer(_testDatabaseDirectory: folder, tracksHotLearning: tracksHotLearning)
        XCTAssertNotNil(server._datasourceForTesting, "the database is open")
        return server
    }

    /// A keyboard that has taken over everything the app has.
    private func makeKeyboard() throws -> DBServer {
        _ = try LimeIME.SyncMetaStore(databaseURL: cold).replaceEpochUUID()
        try app.publishColdSnapshot()
        _ = try LimeIME.SyncDatabaseBootstrap.ensureKeyboardHotDatabase(
            hotDatabaseURL: hot, legacyDatabaseURL: nil, bundledDefaultURL: shipped)
        let keyboard = try makeServer(in: hotDir, tracksHotLearning: true)
        try engine(keyboard).scanAndApply(hasFullAccess: false)
        XCTAssertEqual(try score("你好", "世界", in: hot), ["5"])
        return keyboard
    }

    private func engine(_ keyboard: DBServer) -> TableSyncEngine {
        TableSyncEngine(appGroupBaseURL: coldDir, hotDatabaseURL: hot, dbServer: keyboard)
    }

    /// Runs the first start until it is done.
    private func finish(_ server: DBServer, step: @escaping (String) throws -> Void = { _ in }) throws {
        try withModel {
            for _ in 0..<50 where try needed(server) {
                if try server.runFirstStart(step: step) { break }
                Thread.sleep(forTimeInterval: 0.2)
            }
            XCTAssertFalse(try needed(server))
        }
    }

    /// The same with the present model. The app also does it by itself, and then `runFirstStart` has nothing left to do and returns false.
    private func complete(_ server: DBServer) throws {
        let end = Date().addingTimeInterval(60)
        while try needed(server), try !server.runFirstStart(), Date() < end { Thread.sleep(forTimeInterval: 0.05) }
        XCTAssertFalse(try needed(server), "the first start did not end")
    }

    private func needed(_ server: DBServer) throws -> Bool { try datasource(server).needsFirstStart() }

    /// As in a build with the language model
    private func withModel<T>(_ work: () throws -> T) rethrows -> T {
        let old = SuppliedDatabase.url
        SuppliedDatabase.url = supplied
        defer { SuppliedDatabase.url = old }
        return try work()
    }

    private func datasource(_ server: DBServer) throws -> LimeDB { try XCTUnwrap(server._datasourceForTesting) }

    private func generation() throws -> Int { try LimeIME.SyncMetaStore(databaseURL: cold).generation() }

    private func learned(_ file: URL) throws -> Set<String> {
        guard try !rows(file, "SELECT name FROM sqlite_master WHERE name='ngram'").isEmpty else { return [] }
        return Set(try rows(file, "SELECT context||'|'||word||'|'||userscore FROM ngram WHERE userscore<>0"))
    }

    /// As one input of the keyboard
    private func use(_ phrase: String, in file: URL) throws {
        let batch = try LimeLearn(database: file, off: [])
        XCTAssertTrue(batch.addPhrase(phrase, isPicked: true))
        try batch.apply(to: file)
    }

    private func score(_ first: String, _ next: String, in file: URL) throws -> [String] {
        try rows(file, "SELECT score FROM related WHERE pword='\(first)' AND cword='\(next)'")
    }

    private func relatedFile(_ insert: String) throws -> URL {
        let file = root.appendingPathComponent("\(UUID().uuidString).db")
        try execute("""
            CREATE TABLE related(_id INTEGER PRIMARY KEY AUTOINCREMENT,pword TEXT,cword TEXT,score INTEGER,basescore INTEGER);
            \(insert)
            """, in: file)
        return file
    }

    /// A file with a wrong toneless code
    private func importPhonetic(keepLearned: Bool = false) throws {
        let file = root.appendingPathComponent("\(UUID().uuidString).db")
        try execute("""
            CREATE TABLE custom(_id INTEGER PRIMARY KEY AUTOINCREMENT,code TEXT,code3r TEXT,word TEXT,related TEXT,score INTEGER,basescore INTEGER);
            CREATE TABLE im(_id INTEGER PRIMARY KEY AUTOINCREMENT,code TEXT,title TEXT,desc TEXT,keyboard TEXT,disable BOOLEAN,
                selkey TEXT,endkey TEXT,spacestyle TEXT);
            INSERT INTO custom(code,code3r,word,score,basescore) VALUES('su3cl3','wrong','新好',0,1);
            INSERT INTO im(code,title,desc) VALUES('custom','name','新表');
            """, in: file)
        try importDatabaseFile(server: app, url: file, tableName: "phonetic", restoreLearning: keepLearned)
    }

    private func copy(of file: URL) throws -> Data {
        let copy = root.appendingPathComponent("\(UUID().uuidString).db")
        let queue = try DatabaseQueue(path: file.path)
        try queue.writeWithoutTransaction { try $0.execute(sql: "VACUUM INTO ?", arguments: [copy.path]) }
        try queue.close()
        return try Data(contentsOf: copy)
    }

    private func zip(_ name: String, _ entry: String, _ content: Data) throws -> URL {
        let url = root.appendingPathComponent(name)
        let archive = try Archive(url: url, accessMode: .create)
        try archive.addEntry(with: entry, type: .file, uncompressedSize: Int64(content.count), compressionMethod: .none) { position, size in
            content.subdata(in: Int(position)..<Int(position) + size)
        }
        return url
    }

    private func execute(_ sql: String, in file: URL) throws {
        let queue = try DatabaseQueue(path: file.path)
        try queue.write { try $0.execute(sql: sql) }
        try queue.close()
    }

    private func rows(_ file: URL, _ query: String) throws -> [String] {
        guard FileManager.default.fileExists(atPath: file.path) else { return ["no file \(file.lastPathComponent)"] }
        let queue = try DatabaseQueue(path: file.path)
        defer { try? queue.close() }
        return try queue.read { try String.fetchAll($0, sql: query) }
    }
}
