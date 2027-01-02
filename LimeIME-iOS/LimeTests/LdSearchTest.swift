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
import LimeCoreC
import XCTest
@testable import LimeIME

/// The 連打 search of LIME 7: the rows for lime-core, and what the keyboard gets. The table, the model and the learned words are
/// made up. LdSearchTest.java has the same tests for Android. See LIME7.md.
final class LdSearchTest: XCTestCase {
    // The test target compiles Shared as well. Without these names the tests would mix two copies.
    private typealias DBServer = LimeIME.DBServer
    private typealias FirstStart = LimeIME.FirstStart
    private typealias LdSearch = LimeIME.LdSearch
    private typealias LimeCore = LimeIME.LimeCore
    private typealias LimeDB = LimeIME.LimeDB
    private typealias LimeLd = LimeIME.LimeLd
    private typealias LimeLearn = LimeIME.LimeLearn
    private typealias Mapping = LimeIME.Mapping
    private typealias SearchServer = LimeIME.SearchServer
    private typealias SuppliedDatabase = LimeIME.SuppliedDatabase
    private typealias TableSyncEngine = LimeIME.TableSyncEngine

    private let shipped = RepositoryFiles.url("Database/lime.db")

    private var folder: URL!
    private var server: DBServer!
    private var datasource: LimeDB!
    private var oldSupplied: URL?
    private var lime: URL { folder.appendingPathComponent("lime.db") }
    private var supplied: URL { folder.appendingPathComponent("supplied.db") }

    override func setUpWithError() throws {
        waitForFirstStarts()
        XCTAssertTrue(LdSearch.quick, "快拼 is on in the normal build")
        oldSupplied = SuppliedDatabase.url
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ld-search-𠮷-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: shipped, to: lime)
        try open(lime) { try fill($0) }
        try makeSupplied()
        SuppliedDatabase.url = supplied
        server = DBServer(_testDatabaseDirectory: folder)
        datasource = try XCTUnwrap(server._datasourceForTesting)
        XCTAssertTrue(try server.runFirstStart())
        datasource.setTableName("phonetic")
    }

    override func tearDownWithError() throws {
        waitForFirstStarts()
        LdSearch.quick = true
        SuppliedDatabase.url = oldSupplied
        datasource = nil
        server = nil
        try FileManager.default.removeItem(at: folder)
    }

    // MARK: The rows

    /// With the order of LIME for equal results, without the rows that have no word, and at once in a file of LIME 6 without `ngram`.
    /// 尼 has another tone, so it is at the end (LIME_LD_OTHER_TONE).
    func testTheRowsComeInTheOrderOfLime() throws {
        let file = folder.appendingPathComponent("rows.db")
        try open(file) { db in
            try db.execute(sql: "CREATE TABLE phonetic(_id INTEGER PRIMARY KEY,code TEXT,code3r TEXT,word TEXT,score INTEGER,basescore INTEGER)")
            try fill(db)
            try db.execute(sql: "INSERT INTO phonetic(code,code3r,word) VALUES('su3','su',NULL),('su3','su',' ')")
        }
        for (sort, keys, expected) in [(true, "su3", ["你", "妳", "尼"]), (false, "su3", ["妳", "你", "尼"]), (true, "su", ["尼", "你", "妳"]), (true, "ru2", ["𠮷"])] {
            let session = try session(file, sort: sort)
            defer { session.close() }
            XCTAssertEqual(try XCTUnwrap(session.search(keys)).map(\.text), expected, "\(keys) \(sort)")
        }
        let session = try session(lime)
        XCTAssertNotNil(try session.search("su"))
        session.close()
        XCTAssertNil(try session.search("su"))
        session.close()
        XCTAssertThrowsError(try LimeLd(database: lime, table: "unknown", keyboard: .plain, build: true, quick: false, sort: true, near: false)) {
            XCTAssertEqual(($0 as? LimeLd.Failure)?.code, Int(LIME_ARGUMENT))
        }
    }

    /// The short list is the start of the long one.
    func testAShortListIsTheStartOfTheLongOne() throws {
        let session = try session(lime)
        defer { session.close() }
        session.type("su")
        let all = try XCTUnwrap(session.results(most: 0)).map(\.text)
        XCTAssertGreaterThan(all.count, 2)
        XCTAssertEqual(try session.results(most: 2)?.map(\.text), Array(all.prefix(2)))
        XCTAssertEqual(try session.results(most: 0)?.map(\.text), all)
    }

    /// The grid asks for more while the user scrolls. The mark tells that there is more.
    func testTheListComesInParts() throws {
        let server = phonetic()
        for (i, word) in ["泥", "擬", "妮", "倪", "膩"].enumerated() { add("su3", "su", word, 9 - i) }
        let all = inBackground { server.getMappingByCode("su") }
        XCTAssertFalse(all.contains(where: \.isHasMoreMarkRecord))
        XCTAssertGreaterThan(all.count, 6)
        for most in [2, 4] {
            let part = inBackground { server.getMappingByCode("su", most: most) }
            XCTAssertEqual(part.last?.isHasMoreMarkRecord, true)
            XCTAssertEqual(part.dropLast().map(\.word), all.prefix(part.count - 1).map(\.word))
        }
        XCTAssertEqual(inBackground { server.getMappingByCode("su", most: 500) }.map(\.word), all.map(\.word))
    }

    /// After a write into lime.db, lime-core reads the change before the next key. The keys that the user typed already stay.
    func testTheSessionReadsAChangeBeforeTheNextKey() throws {
        let session = try session(lime)
        defer { session.close() }
        session.prepare()
        session.type("su")
        let before = try XCTUnwrap(session.results(most: 0)).map(\.text)
        session.prepare()
        XCTAssertEqual(try session.results(most: 0)?.map(\.text), before)
        let first = try XCTUnwrap(session.results(most: 0)?.first)
        session.confirm(try XCTUnwrap(session.pick(first)), applied: true)
        session.end()
        add("su3", "su", "泥", 9)
        session.tableChanged()
        session.prepare()
        session.type("su")
        XCTAssertEqual(try session.results(most: 0)?.contains { $0.text == "泥" }, true)
    }

    // MARK: The keyboard

    func testTheKeyboardGetsPhrasesAndCharacters() throws {
        for (keyboard, keys) in [("phonetic", "sucl"), ("standard", "sucl"), ("eten", "nehz"), ("et_41", "nehz")] {
            datasource.phoneticKeyboardType = keyboard
            let list = try XCTUnwrap(search(keys), keyboard)
            XCTAssertEqual(list[0].word, "你好", keyboard)
            XCTAssertTrue(list[0].isExactMatchToCodeRecord)
            XCTAssertEqual(list[0].code, "sucl", "the keys of the table")
            let front = try XCTUnwrap(list.first { $0.word == "你" }, keyboard)
            XCTAssertTrue(front.isPartialMatchToCodeRecord)
            XCTAssertEqual(front.code, "su")
        }
        datasource.phoneticKeyboardType = "phonetic"
        let search = SearchServer(db: datasource)
        search.setTableName("phonetic")
        let all = inBackground { search.getMappingByCode("sucl") }
        XCTAssertTrue(all[0].isComposingCodeRecord)
        XCTAssertEqual(all[1].word, "你好")
        let front = try XCTUnwrap(all.first { $0.word == "你" })
        XCTAssertEqual(search.getRealCodeLength(mapping: front, composing: "sucl"), 2, "a pick of 你 leaves cl")
        XCTAssertEqual(search.getRealCodeLength(mapping: all[1], composing: "sucl"), 4)
    }

    /// As in the present search (DefaultChoiceTest): Space, Enter and the end key write an English word as typed.
    func testAnEnglishWordStaysAsTyped() throws {
        let server = SearchServer(db: datasource)
        server.setTableName("phonetic")
        server.englishCompletionProvider = { $0 == "super" ? ["super", "superb"] : [] }
        server.englishWordProvider = { $0 == "super" }
        for keys in ["super", "super "] {
            let list = inBackground { server.getMappingByCode(keys) }
            XCTAssertNotNil(list.first { $0.word == "你" }?.found, "你 stays on offer, in a list of lime-core")
            XCTAssertTrue(list[0].isDefaultChoice, keys)
            XCTAssertEqual(list[1].word, "superb")
        }
        for keys in ["su", "sucl", "suclcl"] {
            let list = inBackground { server.getMappingByCode(keys) }
            XCTAssertNotNil(list[1].found, keys)
            XCTAssertFalse(list[0].isDefaultChoice, keys)
        }
        XCTAssertGreaterThan(datasource.addRecord("phonetic", row("super", "super", "你噴")), 0)
        let list = inBackground { server.getMappingByCode("super") }
        XCTAssertEqual(list[1].word, "你噴", "a known phrase of all keys")
        XCTAssertFalse(list[0].isDefaultChoice)
    }

    /// 長 has the readings 5; and t;, and the other one is the first row of the word.
    func testAPhraseOfTwoPicksHasTheReadingThatTheUserTyped() throws {
        let server = try addReadings()
        let first = try XCTUnwrap(find("長", server, "5;31o4")), second = try XCTUnwrap(find("輩", server, "1o4"))
        XCTAssertEqual(server.getRealCodeLength(mapping: first, composing: "5;31o4"), 3)
        learn(server, first, second)
        XCTAssertEqual(codes("長輩"), [], "new phrases are learned in ngram")
        XCTAssertEqual(try uses("長輩"), 1)

        let pair = try XCTUnwrap(find("長輩", server, "5;31o4cl3"))
        XCTAssertEqual(pair.readings, ["5;", "1o"])
        XCTAssertEqual(server.getRealCodeLength(mapping: pair, composing: "5;31o4cl3"), 6)
        learn(server, pair, try XCTUnwrap(find("好", server, "cl3")))
        XCTAssertEqual(codes("長輩好"), [], "new phrases are learned in ngram")
        XCTAssertEqual(try uses("長輩好"), 1)
    }

    /// A learned phrase goes to ngram. Existing and hand-added table rows remain available and unchanged.
    func testLearningPhraseKeepsEveryExistingAndHandAddedTableRow() throws {
        let server = phonetic()
        add("su3cl4", "sucl", "你號", 8)
        let old = try XCTUnwrap(find("你號", server, "su3cl4"))
        let oldScore = old.score
        learn(server, try XCTUnwrap(find("妳", server, "su3")), try XCTUnwrap(find("號", server, "cl4")))

        XCTAssertEqual(try rows("SELECT code||' '||score FROM phonetic WHERE word='你號'"), ["su3cl4 0"])
        XCTAssertEqual(try rows("SELECT count(*) FROM phonetic WHERE word='妳號'"), ["0"])
        XCTAssertEqual(try uses("妳號"), 1)
        XCTAssertEqual(Set(try XCTUnwrap(search("su3cl4")).map(\.word).filter { ["你號", "妳號"].contains($0) }), ["你號", "妳號"])
        XCTAssertEqual(try XCTUnwrap(find("你號", server, "su3cl4")).score, oldScore)
    }

    /// A phrase that arrives before the first start stays queued and enters ngram after the first start completes.
    func testLearningPhraseWaitsForTheFirstStart() throws {
        let keyboard = phonetic()
        let first = try XCTUnwrap(find("妳", keyboard, "su3"))
        let second = try XCTUnwrap(find("號", keyboard, "cl4"))
        try open(lime) { try $0.execute(sql: "DELETE FROM metadata WHERE key='lime_first_start'") }
        learn(keyboard, first, second)
        XCTAssertEqual(try uses("妳號"), 0)
        XCTAssertTrue(try server.runFirstStart())
        XCTAssertEqual(try uses("妳號"), 1)
        XCTAssertEqual(try rows("SELECT count(*) FROM phonetic WHERE word='妳號'"), ["0"])
    }

    /// Learned phrases stay in ngram and are searchable through each supported input method.
    func testNewPhraseLearningWorksAcrossInputMethods() throws {
        try addGoWhere()
        let keyboard = phonetic()
        let inputs = [("dayi", "f;", "obp", "f;obp"), ("phonetic", "fm4", "s83", "fm4s83"),
                      ("cj", "gi", "rsql", "girsql"), ("array", "rx", ";g", "rx;g")]
        for (index, (table, firstKeys, secondKeys, phraseKeys)) in inputs.enumerated() {
            keyboard.setTableName(table)
            datasource.setTableName(table)
            let first = try XCTUnwrap(search(firstKeys)?.first { $0.word == "去" }, table + firstKeys)
            let second = try XCTUnwrap(search(secondKeys)?.first { $0.word == "哪" }, table + secondKeys)
            learn(keyboard, first, second)
            try waitForUses("去哪", index + 1)
            XCTAssertEqual(try rows("SELECT count(*) FROM \(table) WHERE word='去哪'"), ["0"], table)
            XCTAssertNotNil(search(phraseKeys)?.first { $0.word == "去哪" }, table + phraseKeys)
        }
    }

    /// The keyboard has its own file. Learning a new phrase changes no row of an input table and leaves nothing of one for the app, and the
    /// flush of the app brings the phrase only to its `ngram`.
    func testANewPhraseReachesTheAppOnlyInNgram() throws {
        try addGoWhere()
        server = DBServer(_testDatabaseDirectory: folder, tracksHotLearning: true)
        datasource = try XCTUnwrap(server._datasourceForTesting)
        let keyboard = phonetic()
        let inputs = [("phonetic", "fm4", "s83", "fm4s83"), ("dayi", "f;", "obp", "f;obp"),
                      ("cj", "gi", "rsql", "girsql"), ("array", "rx", ";g", "rx;g")]
        for (table, _, _, phraseKeys) in inputs { // the phrase that the user added by hand
            datasource.addOrUpdateMappingRecord(table, phraseKeys, "手詞", 0)
        }
        let appGroup = folder.appendingPathComponent("app-group", isDirectory: true)
        try FileManager.default.createDirectory(at: appGroup, withIntermediateDirectories: true)
        let app = appGroup.appendingPathComponent("lime.db")
        let quoted = app.path.replacingOccurrences(of: "'", with: "''")
        let source = try DatabaseQueue(path: lime.path)
        try source.writeWithoutTransaction { try $0.execute(sql: "VACUUM INTO '\(quoted)'") }
        try source.close()
        try open(app) { db in
            try db.execute(sql: "CREATE TABLE IF NOT EXISTS sync_meta(key TEXT PRIMARY KEY, value TEXT)")
            try db.execute(sql: "INSERT OR REPLACE INTO sync_meta(key,value) VALUES('editor_fence_protocol','1')")
        }
        func tables(_ file: URL) throws -> [[String]] {
            let queue = try DatabaseQueue(path: file.path)
            defer { try? queue.close() }
            return try queue.read { db in
                try inputs.map { try String.fetchAll(db, sql: """
                    SELECT _id||'|'||quote(code)||'|'||quote(word)||'|'||quote(score)||'|'||quote(basescore) FROM \($0.0) ORDER BY _id
                    """) }
            }
        }
        try open(lime) { try $0.execute(sql: "CREATE TABLE IF NOT EXISTS sync_meta(key TEXT PRIMARY KEY, value TEXT)") }
        let before = try tables(lime), beforeInApp = try tables(app)
        XCTAssertEqual(try uses("去哪"), 0)
        let engine = TableSyncEngine(appGroupBaseURL: appGroup, hotDatabaseURL: lime, dbServer: server)
        let outbox = try engine.pendingLearningCount() // of the rows that the user added by hand

        for (index, (table, firstKeys, secondKeys, phraseKeys)) in inputs.enumerated() {
            keyboard.setTableName(table)
            datasource.setTableName(table)
            let first = try XCTUnwrap(search(firstKeys)?.first { $0.word == "去" }, table + firstKeys)
            let second = try XCTUnwrap(search(secondKeys)?.first { $0.word == "哪" }, table + secondKeys)
            learn(keyboard, first, second)
            try waitForUses("去哪", index + 1)
            let offered = try XCTUnwrap(search(phraseKeys), table)
            XCTAssertTrue(offered.contains { $0.word == "去哪" }, table)
            XCTAssertTrue(offered.contains { $0.word == "手詞" }, table)
            print("PHRASE-EVIDENCE \(table): ngram uses \(try uses("去哪")), offered \(offered.map(\.word))")
        }
        XCTAssertEqual(try tables(lime), before, "no row of an input table of the keyboard is added or changed")
        XCTAssertEqual(try engine.pendingLearningCount(), outbox, "no new row waits for the app")

        try engine.flushPendingLearning(hasFullAccess: true)
        XCTAssertEqual(try engine.pendingLearningCount(), 0)
        XCTAssertEqual(try uses("去哪", in: app), inputs.count, "the app has the phrase in ngram")
        let inApp = try tables(app)
        for (index, (table, _, _, _)) in inputs.enumerated() {
            // Only the rows that the user added by hand are new in the app, as they were in the keyboard.
            XCTAssertEqual(inApp[index].filter { !$0.contains("'手詞'") }, beforeInApp[index].filter { !$0.contains("'手詞'") }, table)
            XCTAssertEqual(inApp[index].filter { $0.contains("'手詞'") }.count, 1, table)
            XCTAssertFalse(inApp[index].contains { $0.contains("'去哪'") }, table)
            print("PHRASE-EVIDENCE \(table): app rows \(beforeInApp[index].count)->\(inApp[index].count), app ngram \(try uses("去哪", in: app))")
        }
    }

    /// The result has no row number, and Android looks for the word too.
    func testAPickCountsForTheRowThatTheUserTyped() throws {
        let server = try addReadings()
        add("5;3", "5;", "掌", 9)
        server.learnRelatedPhraseAndUpdateScore(try XCTUnwrap(find("長", server, "5;31o4")))
        finish(server)
        let counts = datasource.getMappingByWord("長", table: "phonetic")?.map { "\($0.code) \($0.score)" }
        XCTAssertEqual(counts, ["5;3 1", "t;6 0"], "the score of t;6 came after the first start")
        XCTAssertEqual(try rows("SELECT code||' '||score FROM phonetic WHERE word='長' ORDER BY code"), ["5;3 0", "t;6 9"])
    }

    // MARK: The order of the picks, HOST-STEPS section 6

    /// lime-core counts it in `ngram`. The score in the table stays.
    func testTheSecondResultIsTheFirstOneAfterItsPick() throws {
        let server = phonetic()
        XCTAssertEqual(search("su3")?.prefix(2).map(\.word), ["你", "妳"])
        try take("妳", "su3", server)
        XCTAssertEqual(search("su3")?.prefix(2).map(\.word), ["妳", "你"])
        XCTAssertEqual(try places(), ["su3 妳 1"] + placesAtStart)
        XCTAssertEqual(try rows("SELECT DISTINCT score FROM phonetic WHERE word='妳'"), ["0"])
        XCTAssertEqual(datasource.getRecordList("phonetic", "妳", searchByCode: false, 0, 0).map(\.score), [1], "the order of the page")
        // One accident needs one correction.
        try take("你", "su3", server)
        XCTAssertEqual(search("su3")?.first?.word, "你")
    }

    /// The page has no number. A changed word or code keeps its picks, and an unchanged row writes nothing.
    func testAChangedRowKeepsItsPicks() throws {
        let server = phonetic()
        for _ in 1...2 { try take("妳", "su3", server); try take("你", "su3", server) }
        XCTAssertEqual(try places(), ["su3 你 2", "su3 妳 2"] + placesAtStart)
        func save(_ word: String, as changed: String, _ code: String) throws {
            let old = try XCTUnwrap(datasource.getRecordList("phonetic", word, searchByCode: false, 0, 0).first { $0.word == word && $0.code == "su3" })
            _ = try datasource.performEditorMutation(.updateMapping(table: "phonetic", id: old.id, old: old, code: code, word: changed))
            try open(lime) { try FirstStart.runAgain(in: $0) }
            XCTAssertTrue(try self.server.runFirstStart())
        }
        let before = try rows(everything), scores = try rows("SELECT code||word||score FROM phonetic ORDER BY _id")
        try save("你", as: "你", "su3")
        XCTAssertEqual(try rows(everything), before)
        XCTAssertEqual(try rows("SELECT code||word||score FROM phonetic ORDER BY _id"), scores)
        try save("妳", as: "祢", "su3")
        XCTAssertEqual(try places().filter { $0.contains("祢") }, ["su3 祢 2"])
        try save("你", as: "你", "su4")
        XCTAssertEqual(try places().filter { $0.hasPrefix("su4") }, ["su4 你 2"])
        XCTAssertEqual(search("su3")?.first?.word, "祢")
        _ = try datasource.performEditorMutation(.addMapping(table: "phonetic", code: "su3", word: "擬"))
        XCTAssertEqual(try rows("SELECT score FROM phonetic WHERE word='擬'"), ["0"], "a new row has no picks")
    }

    /// As in LIME 6, each pick counts. So one pick of the second result does not change the order after it.
    func testThePickOfTheFirstResultCounts() throws {
        let server = phonetic()
        try take("你", "su3", server)
        try take("你好", "su3cl3", server)
        XCTAssertEqual(try places(), ["su3 你 1", "su3cl3 你好 4", "su6 尼 2"])
        XCTAssertEqual(try uses("你好"), 3, "the phrase keeps its own rule")
        try take("妳", "su3", server)
        XCTAssertEqual(search("su3")?.first?.word, "你")
        try take("妳", "su3", server)
        XCTAssertEqual(search("su3")?.first?.word, "妳")
    }

    /// For LIME 6 it was a built phrase, so its first character counts. The model of a new installation has 你好, and the new table of 注音 does not.
    func testAPhraseOnlyInTheModelCountsItsFirstCharacter() throws {
        try open(lime) { try $0.execute(sql: "INSERT OR REPLACE INTO ngram(context,word,basescore) VALUES('','妳好',-0.5)") }
        let server = phonetic()
        let sources = try XCTUnwrap(search("su3cl3")?.first { $0.word == "妳好" }?.found).sources
        XCTAssertEqual(sources, 2, "only LIME_LD_MODEL")
        try take("妳好", "su3cl3", server)
        XCTAssertEqual(try places(), ["su3 妳 1"] + placesAtStart)
        server.learnPhrasePref = false
        try take("妳好", "su3cl3", server)
        XCTAssertEqual(try places(), ["su3 妳 1"] + placesAtStart, "自動學習新詞 is off")
    }

    /// The code of the row counts and not the typed keys.
    func testAPickWithoutAToneCountsWithTheTone() throws {
        let server = phonetic()
        for (i, word) in ["任", "認", "刃"].enumerated() { add("bp4", "bp", word, 9 - i) }
        XCTAssertEqual(search("bp")?.first?.word, "任")
        try take("認", "bp", server)
        for keys in ["bp", "bp4"] { XCTAssertEqual(search(keys)?.first?.word, "認", keys) }
        XCTAssertEqual(try places(), ["bp4 認 1"] + placesAtStart)
    }

    /// The session counts the phrase, and LIME only its place.
    func testAPhraseOfTheSessionCountsOneTime() throws {
        let server = phonetic()
        add("su3cl3", "sucl", "妮好", 1)
        try take("妮好", "su3cl3", server)
        XCTAssertEqual(try uses("妮好"), 1)
        XCTAssertTrue(try places().contains("su3cl3 妮好 1"))
    }

    /// Before lime-core can search, the pick goes into the table, and the next start brings it to `ngram`. It is more than the count that is there.
    func testAPickBeforeTheFirstStartIsNotLost() throws {
        let server = phonetic(), picked = try XCTUnwrap(search("su3")?.first { $0.word == "妳" })
        for count in 1...2 {
            try open(lime) { try FirstStart.runAgain(in: $0) }
            server.learnRelatedPhraseAndUpdateScore(picked)
            finish(server)
            XCTAssertEqual(try rows("SELECT score FROM phonetic WHERE word='妳'"), ["\(2 * count - 1)"])
            XCTAssertTrue(try self.server.runFirstStart())
            XCTAssertEqual(try places().filter { $0.contains("妳") }, ["su3 妳 \(2 * count - 1)"])
            server.learnRelatedPhraseAndUpdateScore(picked)
            finish(server)
            XCTAssertEqual(try places().filter { $0.contains("妳") }, ["su3 妳 \(2 * count)"])
        }
        XCTAssertEqual(search("su3")?.first?.word, "妳")
    }

    /// 啟動選取排序 is off. It changes only the order, and the picks count as in LIME 6.
    func testWithoutTheOrderAPickCountsToo() throws {
        let server = phonetic()
        server.sortSuggestions = false
        add("su3cl3", "sucl", "妮好", 1)
        try take("妮好", "su3cl3", server)
        try take("妳", "su3", server)
        XCTAssertEqual(try places(), ["su3 妳 1", "su3cl3 你好 3", "su3cl3 妮好 1", "su6 尼 2"])
        XCTAssertEqual(try uses("妮好"), 1)
    }

    /// The lists of 記住新詞 and the codes of a word have the same order as the typing.
    func testTheOtherListsUseThePlacesToo() throws {
        let server = phonetic(), datasource = datasource!
        for code in ["ji3", "ji4"] { add(code, "ji", "我", 1) }
        XCTAssertEqual(datasource.getMappingByWord("我", table: "phonetic")?.first?.code, "ji3")
        add("ji4", "ji", "臥", 9)
        try take("我", "ji4", server)
        XCTAssertEqual(datasource.getMappingByWord("我", table: "phonetic")?.first?.code, "ji4")
        XCTAssertEqual(inBackground { datasource.completeUnits([.init(key: "", character: "我")]) }.map(\.key), ["ji4"])
        try take("妳", "su3", server)
        XCTAssertEqual(inBackground { datasource.charactersLike(.init(key: "su3", character: "尼")) }.map(\.character), ["尼", "妳", "你"])
    }

    private var placesAtStart: [String] { ["su3cl3 你好 3", "su6 尼 2"] }
    private let everything = "SELECT context||'|'||word||'|'||userscore||'|'||ifnull(customorder,'') FROM ngram ORDER BY 1"

    /// Issue 467: above the pair score of 20, each use of the pair counts the joined phrase one time, with and without 自動學習新詞.
    func testAUseOfALearnedPairCountsThePhraseOneTime() throws {
        add("cl4", "cl", "號", 1)
        // Without 自動學習新詞 only a phrase that the model knows counts.
        try datasource.whileClosed { try open(lime) { try $0.execute(sql: "INSERT OR REPLACE INTO ngram(context,word,basescore) VALUES('','尼號',-3)") } }
        for learnsNew in [true, false] {
            let server = phonetic(), first = learnsNew ? "妳" : "尼"
            server.applyPrefsToDatabase()
            server.learnPhrasePref = learnsNew
            for use in 1...23 {
                for (word, code) in [(first, "su3"), ("號", "cl4")] {
                    server.learnRelatedPhraseAndUpdateScore(Mapping(id: 1, code: code, word: word, score: 0, baseScore: 1,
                                                                    recordType: Mapping.RecordType.exactMatchToCode))
                }
                finish(server)
                XCTAssertEqual(try uses(first + "號"), max(use - 20, 0), "use \(use), 自動學習新詞 \(learnsNew)")
            }
        }
    }

    /// Issue 467: one input with two picks counts the phrase one time, below and above the pair score of 20. The session of lime-core counts it,
    /// and LIME counts it if a pick is not from the session. The keyboard also gives each pick to the list of continuous typing and to the pairs.
    func testAContinuousInputCountsThePhraseOneTime() throws {
        add("cl4", "cl", "號", 1)
        // Without 自動學習新詞 only a phrase that the model knows counts.
        try datasource.whileClosed { try open(lime) { try $0.execute(sql: "INSERT OR REPLACE INTO ngram(context,word,basescore) VALUES('','尼號',-3)") } }
        for learnsNew in [true, false] {
            let server = phonetic(), first = learnsNew ? "妳" : "尼"
            server.applyPrefsToDatabase()
            server.learnPhrasePref = learnsNew
            for use in 1...23 {
                var keys = "su3cl4"
                for (index, word) in [first, "號"].enumerated() {
                    var picked = try XCTUnwrap(search(keys)?.first { $0.word == word }, keys + word)
                    let length = server.getRealCodeLength(mapping: picked, composing: keys)
                    if index == 1 && use % 2 == 0 { picked.found = nil } // As a candidate that is not from the session
                    server.commit(picked, hasKeys: true) {}
                    server.addLDPhrase(picked, ending: index == 1)
                    server.learnRelatedPhraseAndUpdateScore(picked)
                    keys = String(keys.dropFirst(length))
                }
                server.endLdInput()
                finish(server)
                XCTAssertEqual(try uses(first + "號"), use, "use \(use), 自動學習新詞 \(learnsNew)")
            }
        }
    }

    private func places() throws -> [String] {
        try rows("SELECT substr(context,12)||' '||word||' '||userscore FROM ngram WHERE context LIKE '@#phonetic/%' ORDER BY context,word")
    }

    /// As the keyboard: one input with one pick
    private func take(_ word: String, _ keys: String, _ server: SearchServer) throws {
        let picked = try XCTUnwrap(search(keys)?.first { $0.word == word }, keys + word)
        server.commit(picked, hasKeys: true) {}
        server.endLdInput()
        server.learnRelatedPhraseAndUpdateScore(picked)
        finish(server)
    }

    private func rows(_ sql: String) throws -> [String] {
        let queue = try DatabaseQueue(path: lime.path)
        defer { try? queue.close() }
        return try queue.read { try String.fetchAll($0, sql: sql) }
    }

    private func addReadings() throws -> SearchServer {
        var other = row("t;6", "t;", "長")
        other["score"] = 9
        for one in [other, row("5;3", "5;", "長"), row("1o4", "1o", "輩")] { XCTAssertGreaterThan(datasource.addRecord("phonetic", one), 0) }
        XCTAssertEqual(datasource.getMappingByWord("長", table: "phonetic")?.first?.code, "t;6")
        let server = SearchServer(db: datasource)
        server.setTableName("phonetic")
        return server
    }

    private func find(_ word: String, _ server: SearchServer, _ keys: String) -> Mapping? {
        inBackground { server.getMappingByCode(keys) }.first { $0.word == word }
    }

    private func learn(_ server: SearchServer, _ first: Mapping, _ second: Mapping) {
        server.addLDPhrase(first, ending: false)
        server.addLDPhrase(second, ending: true)
        finish(server)
    }

    private func finish(_ server: SearchServer) {
        let done = expectation(description: "the learning has ended")
        server.postFinishInput { done.fulfill() }
        wait(for: [done], timeout: 120)
    }

    /// The reading on the screen of 許氏 and 倚天26 comes from a result without keys that the user did not type. With this lime-core no search of
    /// these keyboards puts a prediction first, so the list is made here.
    func testAPredictionFirstInTheListGivesNoReading() throws {
        let prediction = (code: "su3cl3", keys: 4, flags: LimeLd.unfinished), character = (code: "su3", keys: 3, flags: 0)
        XCTAssertEqual(LimeDB.shownReading([prediction, character])?.code, "su3")
        XCTAssertEqual(LimeDB.shownReading([character, prediction])?.code, "su3")
        // Unfinished, but the user typed all of its code.
        XCTAssertEqual(LimeDB.shownReading([(code: "su3c", keys: 4, flags: LimeLd.unfinished), character])?.code, "su3c")
        XCTAssertNil(LimeDB.shownReading([prediction]))
    }

    /// A failed import changes nothing. After a good one the scores of the file count, and removal leaves no pick of the old list.
    func testImportAndRemovalKeepTheRulesOfTheLearning() throws {
        let server = phonetic()
        try take("妳", "su3", server)
        try take("你號", "su3cl4", server)
        try waitForUses("你號", 1)
        let learning = try rows(everything)
        let source = folder.appendingPathComponent("table.db")
        func write(_ change: String = "SELECT 1") throws {
            try? FileManager.default.removeItem(at: source)
            try open(source) {
                try $0.execute(sql: """
                    CREATE TABLE custom(code TEXT,word TEXT,score INTEGER,basescore INTEGER);
                    INSERT INTO custom VALUES('su3','你',0,50),('su3','妳',0,30),('cl3','好',0,40),('cl4','號',0,20);
                    \(change)
                    """)
            }
        }
        func install() throws { try self.server.importFromAttachedDB(sourcePath: source.path, tableName: "phonetic", publish: false) }
        let phrase = "SELECT word FROM ngram WHERE context='' AND userscore>0 AND word='你號'"
        let waits = "SELECT key FROM lime_core WHERE key LIKE 'lime_forget/%'", decisions = "SELECT name||'|'||removed FROM table_decision"

        try datasource.whileClosed {
            try open(lime) { try $0.execute(sql: """
                CREATE TABLE IF NOT EXISTS lime_core(key TEXT PRIMARY KEY, value TEXT);
                CREATE TRIGGER stop_forget BEFORE INSERT ON lime_core WHEN new.key='lime_forgotten/phonetic' BEGIN SELECT RAISE(ABORT,'stop'); END
                """) }
        }
        let table = codes("妳")
        try write("UPDATE custom SET code='zz';")
        XCTAssertThrowsError(try install(), "the trigger stops the import")
        XCTAssertEqual(try rows(everything), learning)
        XCTAssertEqual(codes("妳"), table)
        try datasource.whileClosed { try open(lime) { try $0.execute(sql: "DROP TRIGGER stop_forget") } }

        try write("UPDATE custom SET score=5 WHERE word='妳';")
        try install()
        XCTAssertTrue(try self.server.runFirstStart())
        XCTAssertEqual(try places(), ["su3 妳 5"])
        XCTAssertEqual(try rows(phrase), ["你號"])
        XCTAssertEqual(try rows(decisions), ["phonetic|0"])

        try self.server.performTableLifecycleMutation(.delete(table: "phonetic", preserveLearning: false, publishImmediately: false))
        XCTAssertEqual(try places(), [])
        XCTAssertEqual(try rows(waits), [])
        XCTAssertEqual(try rows(decisions), ["phonetic|1"])
        XCTAssertEqual(try rows(phrase), ["你號"])

        try write()
        try install()
        _ = try self.server.runFirstStart()
        XCTAssertEqual(try places(), [])
        XCTAssertEqual(try rows(phrase), ["你號"])
        XCTAssertEqual(try rows(decisions), ["phonetic|0"])
    }

    private func codes(_ word: String) -> [String] {
        (datasource.getMappingByWord(word, table: "phonetic") ?? []).map(\.code).sorted()
    }

    /// A key can have two meanings there. The syllable shows the right one, and the learning gets the reading.
    func testKeyboardsWithTwoMeaningsHaveTheSearchToo() throws {
        for (keyboard, both, one) in [("hsu", "nehw", "nef"), ("eten26", "nehz", "nej"), ("et26", "nehz", "nej")] {
            datasource.phoneticKeyboardType = keyboard
            let first = try XCTUnwrap(search(both)?.first)
            XCTAssertEqual(first.word, "你好", keyboard)
            XCTAssertEqual(first.code, "sucl")
            XCTAssertEqual(first.readings, ["su", "cl"])
            XCTAssertTrue(first.isExactMatchToCodeRecord)
            XCTAssertEqual(search(one)?.first { $0.word == "你" }?.code, "su3")
            XCTAssertEqual(datasource.keyToKeyName(one, "phonetic", true), "ㄋㄧˇ", "the reading and not both meanings")
        }
    }

    /// Without them, LIME has no list yet.
    func testTheSearchNeedsTheModelAndAnotherThread() {
        XCTAssertTrue(Thread.isMainThread)
        XCTAssertNil(datasource.searchLd("sucl", build: true, turn: datasource.newLdSearch("sucl")), "never on the main thread")
        SuppliedDatabase.url = nil
        XCTAssertNotNil(search("sucl"), "a build without the model searches in the tables")
        SuppliedDatabase.url = supplied
        XCTAssertNotNil(search("sucl"))
    }

    /// The other search waits up to 5 seconds then.
    func testABusyDatabaseSaysSoAtOnce() throws {
        XCTAssertNotNil(search("sucl"))
        _ = datasource.addRecord("phonetic", row("su3", "su", "擬")) // so that it needs the rows again
        datasource.holdDBConnection()
        assertNilAtOnce()
        datasource.unHoldDBConnection()
        XCTAssertNotNil(search("su")?.first { $0.word == "擬" })

        try datasource.whileClosed {
            XCTAssertFalse(datasource._hasLdSessionForTesting, "the session is closed too")
            assertNilAtOnce()
        }
        XCTAssertNotNil(search("sucl"))
    }

    /// All instances write on one queue. So for a database that is gone there is no try and no pause, and the pick waits.
    func testAPickForADatabaseThatIsGoneIsNotTried() throws {
        let path = folder.appendingPathComponent("gone.db").path
        let database = try LimeIME.ReplaceableDatabaseQueue { try DatabaseQueue(path: path) }
        let ld = LimeIME.LdSearch(database) { false }
        var tries = 0
        ld.raiseScore = { _ in tries += 1; return false }
        try FileManager.default.removeItem(atPath: path)
        XCTAssertFalse(ld.learnPick(.init(table: "phonetic", code: "su3", word: "你", row: 1), []), "it waits")
        XCTAssertEqual(tries, 0)
    }

    /// For example an import. The same connection writes and reads.
    func testAReadDoesNotWaitForALongWrite() throws {
        let path = folder.appendingPathComponent("queue.db").path
        let database = try LimeIME.ReplaceableDatabaseQueue { try DatabaseQueue(path: path) }
        let started = DispatchSemaphore(value: 0), stop = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            try? database.write { _ in
                started.signal()
                stop.wait()
            }
            done.signal()
        }
        started.wait()
        let start = Date()
        XCTAssertNil(try database.readNow(within: 0.05) { try Int.fetchOne($0, sql: "SELECT 1") } ?? nil)
        XCTAssertLessThan(Date().timeIntervalSince(start), 1)
        stop.signal()
        done.wait()
        XCTAssertEqual(try database.readNow(within: 1) { try Int.fetchOne($0, sql: "SELECT 1") }, 1)
        XCTAssertThrowsError(try database.readNow(within: 1) { try $0.execute(sql: "no SQL") })
        try database.whileClosed {
            XCTAssertNil(inBackground { try? database.readNow(within: 1) { _ in 1 } })
        }
        try database.close()
    }

    func testAChangeOfTheTableIsThereAtOnce() throws {
        func has(_ keys: String, _ word: String) -> Bool { search(keys)?.contains { $0.word == word } ?? false }
        XCTAssertFalse(has("su", "擬"))
        let id = datasource.addRecord("phonetic", row("su3", "su", "擬"))
        XCTAssertGreaterThan(id, 0)
        XCTAssertTrue(has("su", "擬"), "a new row")
        datasource.deleteRecord("phonetic", "_id=?", ["\(id)"])
        XCTAssertFalse(has("su", "擬"), "a deleted row")

        // A character with a longer code than all others
        XCTAssertFalse(has("tj;4", "創"))
        _ = datasource.addRecord("phonetic", row("tj;4", "tj;", "創"))
        XCTAssertTrue(has("tj;4", "創"))

        // Another connection, as the synchronization or the keyboard in another app
        try open(lime) { try $0.execute(sql: "INSERT INTO phonetic(code,code3r,word,score,basescore) VALUES('su3','su','擬',0,1)") }
        XCTAssertTrue(has("su", "擬"), "a row from another connection")
    }

    /// The keyboard says it after each commit and each cancel, on the main thread, also if a search runs.
    func testTheNextInputWorksAfterTheEndOfTheLast() {
        for i in 0..<50 {
            XCTAssertEqual(search("sucl")?.first?.word, "你好")
            datasource.endLdInput([])
            datasource.endLdInput([])
            let words = search("su")?.map(\.word) ?? []
            XCTAssertTrue(words.contains("你") && words.first != "你好", "你好 is only a prediction: \(words)")
            if i % 2 == 0 { datasource.endLdInput([]) }
        }
    }

    /// The user types fast, and the threads come in the wrong order. No old one does the present search.
    func testASearchForAnOlderKeyEndsAtOnce() {
        let server = SearchServer(db: datasource), datasource = datasource!
        server.setTableName("phonetic")
        func words(_ keys: String, _ turn: Int?) -> [String] { inBackground { server.getMappingByCode(keys, turn: turn) }.map(\.word) }
        let second = server.newLdSearch("suc"), third = server.newLdSearch("sucl")
        XCTAssertEqual(words("sucl", third).dropFirst().first, "你好")
        XCTAssertEqual(words("suc", second), [], "the older key")
        XCTAssertEqual(words("sucl", third).dropFirst().first, "你好", "it stops only the older ones")
        XCTAssertEqual(inBackground { datasource.searchLd("suc", build: true, turn: second) }?.count, 0, "no list, and not the present search")

        server.endLdInput() // a commit, while the thread of the last key has not started yet
        XCTAssertEqual(words("sucl", third), [])
        XCTAssertEqual(words("sucl", nil).dropFirst().first, "你好")
    }

    /// The next key comes, or the file closes, while this search starts.
    func testANewKeyStopsTheSearchThatRuns() throws {
        let path = lime.path
        let database = try LimeIME.ReplaceableDatabaseQueue { try DatabaseQueue(path: path) }
        var search: LdSearch!
        // LdSearch asks before each search, and this runs in the thread of the search.
        var reads = 0, newKeyAt = -1, stopAt = -1
        search = LdSearch(database) {
            defer { reads += 1 }
            if reads == newKeyAt { _ = search.newSearch("suc") }
            return reads == stopAt
        }
        let options = LdSearch.Options(table: "phonetic", keyboard: .standard, build: true, sort: true, unfinished: false)
        func find() -> Int? { search.search("su", options, turn: search.newSearch("su"), most: 0)?.count }
        XCTAssertGreaterThan(try XCTUnwrap(find()), 0)

        newKeyAt = reads
        XCTAssertEqual(find(), 0, "a newer key")
        stopAt = reads
        XCTAssertNil(find(), "an import closes the file")
        XCTAssertGreaterThan(try XCTUnwrap(find()), 0)
        search.close()
        try database.close()
        search = nil
    }

    /// The keys that a pick takes, with tones, a Space and another keyboard.
    func testAPickTakesItsKeys() throws {
        let server = SearchServer(db: datasource)
        server.setTableName("phonetic")
        for (keys, word, taken) in [("su3cl3", "你", 3), ("su3cl3", "你好", 6), ("sucl", "你", 2), ("su3cl", "你好", 5), ("sucl3", "你", 2)] {
            let pick = try XCTUnwrap(find(word, server, keys), keys + word)
            XCTAssertEqual(server.getRealCodeLength(mapping: pick, composing: keys), taken, keys + word)
        }
        let withSpace = try XCTUnwrap(find("你好", server, "sucl "))
        XCTAssertGreaterThanOrEqual(server.getRealCodeLength(mapping: withSpace, composing: "sucl "), 4)
        datasource.phoneticKeyboardType = "eten"
        XCTAssertEqual(server.getRealCodeLength(mapping: try XCTUnwrap(find("你", server, "nehz")), composing: "nehz"), 2)
        XCTAssertEqual(server.getRealCodeLength(mapping: try XCTUnwrap(find("你好", server, "nehz")), composing: "nehz"), 4)
    }

    // MARK: 快拼

    /// The switch off, a model without the index, and an index that lime-core cannot use: all lists are the ones of 連打 alone.
    func testWithoutTheSwitchOrTheIndexTheListsAreThoseOfLd() throws {
        let plain = folder.appendingPathComponent("plain.db"), indexed = folder.appendingPathComponent("indexed.db")
        try datasource.whileClosed { [lime] in for file in [plain, indexed] { try FileManager.default.copyItem(at: lime, to: file) } }
        for file in [plain, indexed] { try addPhrase(file) }
        try addIndex(indexed)
        let keys = ["s", "su", "su3", "suc", "su3c", "sucl", "sucl ", "su3cl3", "su3cl4", "sc", "sc4", "sucls", "sus"]
        let expected = try lists(plain, quick: false, .off, keys)
        XCTAssertEqual(expected[5].first?.hasPrefix("你好 4 "), true)
        XCTAssertFalse(expected[9].contains { $0.hasPrefix("你好 ") }, "sc is no 連打")
        XCTAssertEqual(try lists(indexed, quick: false, .off, keys), expected, "the switch is off")
        XCTAssertEqual(try lists(plain, quick: true, .noIndex, keys), expected, "a model without the index")
        for (i, damage) in ["UPDATE metadata SET value='2' WHERE key='quick'", "DROP TABLE quick", "DROP TABLE quick_keys"].enumerated() {
            let file = folder.appendingPathComponent("damaged\(i).db")
            try FileManager.default.copyItem(at: indexed, to: file)
            try open(file) { try $0.execute(sql: damage) }
            XCTAssertEqual(try lists(file, quick: true, .noIndex, keys), expected, damage)
        }
        XCTAssertNotEqual(try lists(indexed, quick: true, .ready, keys)[9], expected[9])
        XCTAssertEqual(try lists(indexed, table: "custom", quick: true, .off, ["sc"]), [[]], "another table has no 快拼")
    }

    /// Each list as text, with all that lime-core tells.
    private func lists(_ file: URL, table: String = "phonetic", quick: Bool, _ state: LimeLd.Quick, _ keys: [String], line: UInt = #line) throws -> [[String]] {
        let session = try LimeLd(database: file, table: table, keyboard: .standard, build: true, quick: quick, sort: true, near: false)
        defer { session.close() }
        XCTAssertEqual(session.quick, state, line: line)
        return try keys.map { try XCTUnwrap(session.search($0)).map { "\($0.text) \($0.keys) \($0.sources) \($0.flags) \($0.cuts)" } }
    }

    /// 你好 has three uses in the table, and 你號 none. One key of 快拼 is no reading, so nothing learns `sc` as the code of both characters.
    func testQuickIsInTheListIfTheSwitchIsOnAndTheModelHasTheIndex() throws {
        try datasource.whileClosed { try addPhrase(lime) }
        LdSearch.quick = false
        XCTAssertEqual(words("sucl", build: true).first, "你好")
        XCTAssertFalse(datasource._hasLdQuickForTesting, "the switch is off")
        let before = words("suc", build: true)
        LdSearch.quick = true
        XCTAssertEqual(words("sucl", build: true).first, "你好")
        XCTAssertFalse(datasource._hasLdQuickForTesting, "no index")
        try datasource.whileClosed { try addIndex(lime) }

        for keys in ["sc", "sc4"] { // No character has this tone, so it does not end 快拼.
            XCTAssertEqual(words(keys, build: true).prefix(2), ["你好", "你號"], keys)
        }
        XCTAssertTrue(datasource._hasLdQuickForTesting)
        XCTAssertEqual(words("suc", build: true).prefix(2), before.prefix(2), "連打 keeps its first places")
        let server = phonetic(), pair = try XCTUnwrap(find("你號", server, "sc"))
        XCTAssertEqual(pair.found?.flags, LimeLd.shortCode)
        XCTAssertEqual(pair.found?.cuts, [1, 1])
        XCTAssertEqual(pair.readings, ["", ""])
        XCTAssertTrue(pair.isExactMatchToCodeRecord)
        XCTAssertEqual(server.getRealCodeLength(mapping: pair, composing: "sc"), 2)
        learn(server, pair, try XCTUnwrap(find("好", server, "cl3")))
        XCTAssertEqual(codes("你號好"), [], "new phrases are learned in ngram")
        XCTAssertEqual(try uses("你號好"), 1)

        for _ in 0..<6 {
            try pick(server, "sc", "你號")
            server.endLdInput()
        }
        try waitForUses("你號", 6)
        XCTAssertEqual(words("sc", build: true).first, "你號", "more uses than 你好")
        LdSearch.quick = false
        XCTAssertFalse(words("sucl", build: true).isEmpty)
        XCTAssertFalse(datasource._hasLdQuickForTesting, "the switch makes a new session")
    }

    private func addPhrase(_ file: URL) throws {
        try open(file) { try $0.execute(sql: "INSERT INTO ngram(context,word,basescore) VALUES('','你號',-3.8)") }
    }

    /// The form 1 of scripts/build_quick_index.py in lime-core
    private func addIndex(_ file: URL) throws {
        try open(file) {
            try $0.execute(sql: """
                CREATE TABLE quick(code TEXT PRIMARY KEY,words TEXT NOT NULL) WITHOUT ROWID;
                CREATE TABLE quick_keys(word TEXT PRIMARY KEY,keys TEXT NOT NULL) WITHOUT ROWID;
                INSERT INTO quick VALUES('sc','你好 你號');
                INSERT INTO quick_keys VALUES('你','s'),('妳','s'),('尼','s'),('好','c'),('號','c');
                INSERT INTO metadata VALUES('quick','1');
                """)
        }
    }

    // MARK: The learning of lime-core

    /// The session counts it: 你 leaves cl4, and 號 takes them.
    func testTwoPicksOfOneInputAreOneUse() throws {
        let server = phonetic()
        try pick(server, "su3cl4", "你")
        try pick(server, "cl4", "號")
        server.endLdInput()
        try waitForUses("你號", 1)
        let sources = try XCTUnwrap(search("su3cl4")?.first { $0.word == "你號" }?.found).sources
        XCTAssertNotEqual(sources & Int(LIME_LD_LEARNED), 0, "and the search has it")

        func end() {
            server.endLdInput()
            datasource.finishLdWriting()
        }
        XCTAssertEqual(search("su3cl4")?.first?.word, "你號")
        try pick(server, "su3cl4", "你號")
        end()
        XCTAssertEqual(try uses("你號"), 1, "the first result only confirms the order")
        try pick(server, "su3cl4", "妳號")
        _ = server.newLdSearch("su3") // a new input, and then the user stops
        end()
        XCTAssertEqual(try uses("妳號"), 1, "a pick that takes all keys ends its phrase, and the next keys are a new input")
        XCTAssertEqual(try uses("你號"), 0, "the user did not want the first result")

        XCTAssertEqual(search("su3cl4")?.first?.word, "妳號")
        add("su3cl4", "sucl", "妮號", 1)
        try pick(server, "su3cl4su3", "妮號")
        _ = server.newLdSearch("su3") // the keys that are left, and then the user stops
        end()
        XCTAssertEqual(try uses("妮號"), 0, "one pick with a rest is no use")
    }

    /// A supplied phrase and a joined one have no ×. A removal that the user made earlier still holds, and 記住新詞 ends it.
    func testASuppliedPhraseCannotBeRemovedAndAnEarlierRemovalComesBack() throws {
        let datasource = datasource!, file = lime
        datasource.setTableName("phonetic")
        for (keys, word, units) in [("su3cl3", "你好", [("su3", "你"), ("cl3", "好")]), ("su3cl4", "你號", [("su3", "你"), ("cl4", "號")])] {
            func found() -> Mapping? { search(keys)?.first { $0.word == word } }
            let phrase = try XCTUnwrap(found(), word)
            XCTAssertFalse(LimeDB.isRemovable(phrase), word)
            XCTAssertFalse(inBackground { datasource.removeLearned(phrase) })
            XCTAssertNotNil(found(), word)
            _ = try inBackground { Result { try LimeIME.LimePhrases.block(word, table: "phonetic", in: file) } }.get()
            try datasource.whileClosed {}
            XCTAssertNil(found(), "removed earlier")
            XCTAssertTrue(inBackground { datasource.remember(units.map { .init(key: $0.0, character: $0.1) }) })
            XCTAssertNotNil(found(), "記住新詞")
        }
    }

    /// 編輯字碼: a new code, a changed one with its picks, and a removed one.
    func testTheCodesOfAWordCanBeAddedChangedAndRemoved() throws {
        let datasource = datasource!
        datasource.setTableName("phonetic")
        let before = codes("你好")
        XCTAssertEqual(inBackground { datasource.codes(of: "你好") }.sorted(), before)
        XCTAssertTrue(datasource.codeKeys().contains { $0.key == "s" && $0.name == "ㄋ" })
        XCTAssertTrue(inBackground { datasource.changeCode(of: "你好", from: nil, to: "zzz") })
        XCTAssertFalse(inBackground { datasource.changeCode(of: "你好", from: nil, to: "zzz") }, "it is there")
        XCTAssertEqual(codes("你好"), (before + ["zzz"]).sorted())
        XCTAssertTrue(search("zzz")?.contains { $0.word == "你好" } == true)

        try open(lime) { try $0.execute(sql: "INSERT INTO ngram(context,word,userscore) VALUES('@#phonetic/zzz','你好',3)") }
        XCTAssertTrue(inBackground { datasource.changeCode(of: "你好", from: "zzz", to: "zzx") })
        XCTAssertEqual(codes("你好"), (before + ["zzx"]).sorted())
        try open(lime) {
            XCTAssertEqual(try Int.fetchOne($0, sql: "SELECT userscore FROM ngram WHERE context='@#phonetic/zzx' AND word='你好'"), 3, "the picks move")
        }
        XCTAssertTrue(inBackground { datasource.changeCode(of: "你好", from: "zzx", to: nil) })
        XCTAssertEqual(codes("你好"), before)
    }

    /// The keys of the panel are those of the user's layout, and the code stays a code of the table.
    func testTheCodeKeysFollowThePhoneticLayout() {
        datasource.setTableName("phonetic")
        for (layout, cap) in [("standard", "s"), ("et_41", "n"), ("hsu", ""), ("eten26", "")] {
            datasource.phoneticKeyboardType = layout
            XCTAssertEqual(datasource.codeKeys().first { $0.key == "s" }.map { [$0.name, $0.cap] }, ["ㄋ", cap], layout)
        }
    }

    /// A code of 編輯字碼 is a wish to have the word, so a removed phrase comes back.
    func testANewCodeTakesBackARemoval() throws {
        let datasource = datasource!
        datasource.setTableName("phonetic")
        let file = lime
        _ = try inBackground { Result { try LimeIME.LimePhrases.block("你好", table: "phonetic", in: file) } }.get()
        try datasource.whileClosed {}
        XCTAssertFalse(try XCTUnwrap(search("su3cl3")).contains { $0.word == "你好" })
        XCTAssertTrue(inBackground { datasource.changeCode(of: "你好", from: nil, to: "zzz") })
        XCTAssertTrue(try XCTUnwrap(search("su3cl3")).contains { $0.word == "你好" })
        XCTAssertTrue(try XCTUnwrap(search("zzz")).contains { $0.word == "你好" })
    }

    /// The keyboard has its own file. A change of 編輯字碼 goes to the file of the app too.
    func testAChangedCodeIsInTheFileOfTheAppToo() throws {
        let datasource = datasource!, app = folder.appendingPathComponent("app.db")
        datasource.setTableName("phonetic")
        try datasource.whileClosed { [lime] in try FileManager.default.copyItem(at: lime, to: app) }
        func count(_ file: URL, _ code: String) throws -> Int {
            var found = 0
            try open(file) { found = try Int.fetchOne($0, sql: "SELECT count(*) FROM phonetic WHERE code=? AND word='你好'", arguments: [code]) ?? 0 }
            return found
        }
        for (old, new) in [(nil, "zzz"), ("zzz", "zzx"), ("zzx", nil)] as [(String?, String?)] {
            XCTAssertTrue(inBackground { datasource.changeCode(of: "你好", from: old, to: new, appDatabase: app) })
            for file in [lime, app] {
                if let old { XCTAssertEqual(try count(file, old), 0, "\(file.lastPathComponent) \(old)") }
                if let new { XCTAssertEqual(try count(file, new), 1, "\(file.lastPathComponent) \(new)") }
            }
        }
    }

    /// ×: neither the search nor the learning brings the phrase back, and its characters stay. 記住新詞 brings it back.
    func testARemovedPhraseStaysAwayUntilTheUserWantsItAgain() throws {
        let datasource = datasource!, server = phonetic()
        XCTAssertFalse(LimeDB.isRemovable(try XCTUnwrap(search("su3cl4")?.first { $0.word == "你號" })), "LIME only joins it now")
        try pick(server, "su3cl4", "你")
        try pick(server, "cl4", "號")
        server.endLdInput()
        try waitForUses("你號", 1)
        let list = try XCTUnwrap(search("su3cl4")), learned = try XCTUnwrap(list.first { $0.word == "你號" })
        XCTAssertTrue(LimeDB.isRemovable(learned))
        XCTAssertFalse(LimeDB.isRemovable(try XCTUnwrap(list.first { $0.word == "你" })), "a character")
        XCTAssertFalse(LimeDB.isRemovable(try XCTUnwrap(search("su3cl3")?.first { $0.word == "你好" })), "a phrase of the table")
        XCTAssertFalse(inBackground { datasource.removeLearned(list.first { $0.word == "你" }!) })
        XCTAssertTrue(inBackground { datasource.removeLearned(learned) })
        func words() throws -> [String] { try XCTUnwrap(search("su3cl4")).map(\.word) }
        XCTAssertFalse(try words().contains("你號"))
        XCTAssertTrue(try words().contains("你"))
        try pick(server, "su3cl4", "你")
        try pick(server, "cl4", "號")
        server.endLdInput()
        datasource.finishLdWriting()
        XCTAssertFalse(try words().contains("你號"), "learned again")

        XCTAssertFalse(inBackground { datasource.remember([.init(key: "su3", character: "你"), .init(key: "", character: "號")]) }, "no code")
        XCTAssertTrue(inBackground { datasource.remember([.init(key: "su3", character: "你"), .init(key: "cl4", character: "號")]) })
        XCTAssertEqual(try words().first, "你號")
    }

    /// The typed keys can be without a tone, or unknown. 記住新詞 needs the complete code of each character.
    func testTheUnitsOfAPhraseHaveCompleteCodes() throws {
        let datasource = datasource!
        let typed = LimeDB.typedUnits(try XCTUnwrap(search("sucl4")?.first { $0.word == "你號" }))
        XCTAssertEqual(typed, [.init(key: "su", character: "你"), .init(key: "cl4", character: "號")])
        let units = inBackground { datasource.completeUnits(typed + [.init(key: "", character: "尼"), .init(key: "su3", character: "龘")]) }
        XCTAssertEqual(units.map(\.key), ["su3", "cl4", "su6", ""])
        XCTAssertEqual(inBackground { datasource.charactersLike(units[0]) }, [units[0], .init(key: "su3", character: "妳"), .init(key: "su6", character: "尼")])
    }

    /// lime-core takes no key between a pick and its end. The key waits, and the phrase stays complete.
    func testAKeyDuringTheCommitComesAfterIt() throws {
        let server = phonetic(), datasource = datasource!
        try pick(server, "su3cl", "你") { _ = server.newLdSearch("cl4") }
        let turn = datasource.newLdSearch("cl4")
        let second = inBackground { datasource.searchLd("cl4", build: true, turn: turn) }?.first { $0.word == "號" }
        server.commit(try XCTUnwrap(second), hasKeys: true) {}
        server.endLdInput()
        try waitForUses("你號", 1)
    }

    /// The learning of the last input can come after the end of the database. GRDB stopped the process then.
    func testAReadOfAClosedDatabaseIsOnlyAnError() throws {
        let queue = try LimeIME.ReplaceableDatabaseQueue { [lime] in try DatabaseQueue(path: lime.path) }
        XCTAssertEqual(try queue.readNow(within: 1) { try Int.fetchOne($0, sql: "SELECT 1") }, 1)
        XCTAssertThrowsError(try queue.readNow(within: 1) { try $0.execute(sql: "DELETE FROM phonetic") }, "only a read")
        XCTAssertEqual(try queue.readNow(within: 1, FirstStart.canSearch), true)
        try queue.close()
        for _ in 0..<2 { XCTAssertThrowsError(try queue.readNow(within: 1, FirstStart.canSearch)) }
    }

    /// The keys stay, so the user can pick again. In LIME for iOS, a commit cannot fail.
    func testACommitThatFailsIsNoPick() throws {
        let session = try session(lime)
        defer { session.close() }
        session.type("su3cl4")
        for applied in [false, true] {
            let found = try XCTUnwrap(session.results(most: 0)?.first { $0.text == "你號" })
            let action = try XCTUnwrap(session.pick(found))
            XCTAssertNil(session.pick(found), "one pick at a time")
            session.confirm(action, applied: applied)
        }
        session.end()
        try XCTUnwrap(session.finish([])).apply(to: lime)
        XCTAssertEqual(try uses("你號"), 1)
    }

    /// A pick from the present search, also only one of them: LIME counts the whole input, and the session nothing.
    func testAPickOfThePresentSearchMakesLimeCountTheInput() throws {
        let server = phonetic()
        try pick(server, "su3cl4", "你", fromLimeCore: false)
        try pick(server, "cl4", "號")
        server.endLdInput()
        try waitForUses("你號", 1)
        try pick(server, "su3cl4", "你")
        try pick(server, "cl4", "號", fromLimeCore: false)
        server.endLdInput()
        try waitForUses("你號", 2)
        try pick(server, "su3cl4", "你")
        try datasource.whileClosed {} // a new session, which does not know 你
        try pick(server, "cl4", "號")
        server.endLdInput()
        try waitForUses("你號", 3)
        let datasource = datasource!
        try pick(server, "su3cl4", "你") { // a new session during the commit
            do { try datasource.whileClosed {} } catch { XCTFail("\(error)") }
        }
        try pick(server, "cl4", "號")
        server.endLdInput()
        try waitForUses("你號", 4)
    }

    /// 許氏, 倚天 26 and the tables without 連打 have no session.
    func testOtherTablesLearnPhrasesToo() throws {
        let server = phonetic()
        datasource.setTableName("cj")
        for text in ["板橋", "板", "😀😀", "ab", "一二三四五", "3C店", "新店", "陳醫師"] {
            _ = server.newLdSearch("abc")
            server.commit(Mapping(id: 0, code: "abc", word: text, score: 0, baseScore: 0, recordType: Mapping.RecordType.exactMatchToCode), hasKeys: true, isFirst: text == "新店") {}
            server.endLdInput()
        }
        try waitForUses("陳醫師", 1)
        for text in ["板橋", "一二三四五", "3C店"] { XCTAssertEqual(try uses(text), 1, text) }
        for text in ["板", "😀😀", "ab"] { XCTAssertEqual(try uses(text), 0, text) }
        XCTAssertEqual(try uses("新店"), 0, "the first result only confirms the order")
        server.commit(Mapping(id: 0, code: "", word: "關聯", score: 0, baseScore: 0, recordType: Mapping.RecordType.relatedPhrase), hasKeys: false) {}
        server.endLdInput()
        let datasource = datasource!
        inBackground { datasource.learnLdPhrases(["分開", "一二三四五", "3C店"], isPicked: false, []) }
        for text in ["一二三四五", "3C店"] { XCTAssertEqual(try uses(text), 1, "LIME joined it: \(text)") }
        XCTAssertEqual(try uses("分開"), 1, "it is there at the end of the call")
        XCTAssertEqual(try uses("關聯"), 0)
    }

    /// 自動學習新詞 is off: the known phrases still count.
    func testWithoutNewPhrasesTheKnownOnesCount() throws {
        let server = phonetic()
        server.learnPhrasePref = false
        for input in [("su3cl4", "你", "cl4", "號"), ("su3cl3", "你", "cl3", "好")] {
            try pick(server, input.0, input.1)
            try pick(server, input.2, input.3)
            server.endLdInput()
        }
        try waitForUses("你好", 4)
        XCTAssertEqual(try uses("你號"), 0)
    }

    /// A restore: what was typed before it does not come into the restored database.
    func testARestoreDropsWhatWasTypedBefore() throws {
        let backup = folder.appendingPathComponent("backup.db"), server = phonetic()
        try datasource.whileClosed { [lime] in try FileManager.default.copyItem(at: lime, to: backup) }
        try pick(server, "su3cl4", "你")
        try pick(server, "cl4", "號")
        try self.server.replaceDatabaseFromSnapshot(backup)
        server.endLdInput()
        datasource.finishLdWriting()
        datasource = try XCTUnwrap(self.server._datasourceForTesting) // The restore closed the old one, and the keyboard asks for the present one.
        let now = phonetic()
        try pick(now, "su3cl3", "你")
        try pick(now, "cl3", "好")
        now.endLdInput()
        try waitForUses("你好", 4)
        XCTAssertEqual(try uses("你號"), 0)
    }

    func testABatchCountsOneTime() throws {
        let batch = try LimeLearn(database: lime, off: [])
        let before = try uses("你")
        XCTAssertTrue(batch.addPhrase("你", isPicked: true), "no phrase, so it has no effect")
        XCTAssertTrue(batch.addPhrase("你號", isPicked: false))
        for _ in 0..<2 { try batch.apply(to: lime) }
        XCTAssertEqual(try uses("你號"), 1)
        XCTAssertEqual(try uses("你"), before)
        XCTAssertThrowsError(try LimeLearn(database: folder.appendingPathComponent("missing.db"), off: [])) {
            XCTAssertEqual(($0 as? LimeLd.Failure)?.code, Int(LIME_NO_DATABASE))
        }
    }

    /// The learning writes into the same file. That is no change of the table, so the session stays and needs no new look at the codes.
    func testTheSearchGoesOnAfterItsOwnLearning() throws {
        let server = phonetic()
        for _ in 0..<3 {
            try pick(server, "su3cl3", "你")
            try pick(server, "cl3", "好")
            server.endLdInput()
            datasource.finishLdWriting()
            XCTAssertEqual(search("sucl")?.first?.word, "你好")
            XCTAssertTrue(datasource._hasLdSessionForTesting)
        }
        XCTAssertEqual(try uses("你好"), 6)
    }

    /// The SQLite of Apple refuses a write at once while another connection of this process reads the file with a read-only connection, as
    /// lime-core does. Android has no such error. The many marks make each read after a write long, so that they meet often.
    func testEachPhraseIsCountedDuringSearches() throws {
        try open(lime) {
            try $0.execute(sql: """
                WITH RECURSIVE n(i) AS (SELECT 0 UNION ALL SELECT i+1 FROM n WHERE i<30000)
                INSERT INTO ngram(context,word,customorder) SELECT '@test',char(0x4E00+i/200)||char(0x4E00+i%200),-2 FROM n
                """)
        }
        let options = LdSearch.Options(table: "phonetic", keyboard: .standard, build: true, sort: true, unfinished: false)
        let old = try uses("你好"), rounds = 200
        let path = lime.path
        let search = LdSearch(try LimeIME.ReplaceableDatabaseQueue { try DatabaseQueue(path: path) }) { false }
        defer { search.close() }
        let stop = DispatchSemaphore(value: 0), ended = DispatchGroup()
        var lists = 0
        DispatchQueue.global(qos: .userInteractive).async(group: ended) {
            while stop.wait(timeout: .now()) == .timedOut {
                for keys in ["su", "su3", "su3cl", "su3cl3"] {
                    let turn = search.newSearch(keys)
                    if search.search(keys, options, turn: turn, most: 0)?.isEmpty == false { lists += 1 }
                    Thread.sleep(forTimeInterval: 0.002)
                }
            }
        }
        var late = 0, slowest = 0.0
        for _ in 0..<rounds {
            let start = Date()
            search.learn(["你好"], isPicked: true, [])
            slowest = max(slowest, Date().timeIntervalSince(start))
            if search._waitingForTesting > 0 { late += 1 }
        }
        stop.signal()
        ended.wait()
        NSLog("LdSearchTest: %ld lists during %ld writes, the slowest write %.0f ms", lists, rounds, slowest * 1000)
        XCTAssertGreaterThan(lists, rounds / 10, "the searches ran at the same time")
        XCTAssertEqual(late, 0, "a write failed and waits for the next input")
        XCTAssertEqual(try uses("你好"), old + rounds, "each one counts")
    }

    // MARK: A write that is not possible

    func testMissingTablePickIsWrittenOnceAfterTheTableAppears() throws {
        try open(lime) {
            try $0.execute(sql: "DELETE FROM metadata WHERE key='lime_first_start'")
            try $0.execute(sql: "DROP TABLE phonetic")
        }
        let start = ProcessInfo.processInfo.systemUptime
        try datasource.learnPick(Mapping(id: 1, code: "a", word: "學", score: 0, baseScore: 0,
                                         recordType: Mapping.RecordType.exactMatchToCode), tableName: "phonetic", [])
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 15)
        try open(lime) {
            try $0.execute(sql: "CREATE TABLE phonetic(_id INTEGER PRIMARY KEY AUTOINCREMENT,code TEXT,code3r TEXT,word TEXT,score INTEGER,basescore INTEGER)")
            try $0.execute(sql: "INSERT INTO phonetic(_id,code,code3r,word,score,basescore) VALUES(1,'a','a','學',0,0)")
        }
        let score = "SELECT score FROM phonetic WHERE code='a' AND word='學'"
        datasource.finishLdWriting()
        XCTAssertEqual(try rows(score), ["1"])
        // Past the later tries of 1 and 2 seconds
        Thread.sleep(forTimeInterval: 4)
        datasource.finishLdWriting()
        XCTAssertEqual(try rows(score), ["1"], "once")
    }

    func testPhraseBeforeFirstStartDoesNotHoldTheLearningQueue() throws {
        try open(lime) { try $0.execute(sql: "DELETE FROM metadata WHERE key='lime_first_start'") }
        datasource.learnLdPhrases(["妳號"], isPicked: false, [])
        let start = ProcessInfo.processInfo.systemUptime
        datasource.learnLdPhrases(["號妳"], isPicked: false, [])
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 5)
        XCTAssertTrue(try datasource.needsFirstStart())
        XCTAssertTrue(try server.runFirstStart())
        try waitForUses("妳號", 1)
        try waitForUses("號妳", 1)
    }

    func testFailedPickDoesNotHoldTheFollowingPhrase() throws {
        let path = lime.path
        let queue = try LimeIME.ReplaceableDatabaseQueue { try DatabaseQueue(path: path) }
        let search = LdSearch(queue) { false }
        let lock = NSLock()
        var isThere = false, raised = 0
        search.raiseScore = { _ in
            try lock.withLock {
                guard isThere else { throw NSError(domain: "LdSearchTest", code: 1) }
                raised += 1
                return true
            }
        }
        defer {
            search.close()
            try? queue.close()
        }
        XCTAssertFalse(search.learnPick(LdSearch.Pick(table: "missing", code: "a", word: "學", row: 1), []))
        search.learn(["妳號"], isPicked: false, [])
        try waitForUses("妳號", 1)
        XCTAssertEqual(search._waitingForTesting, 1, "only the pick waits")
        lock.withLock { isThere = true }
        search.finishWriting()
        search.finishWriting()
        XCTAssertEqual(search._waitingForTesting, 0)
        XCTAssertEqual(lock.withLock { raised }, 1)
        XCTAssertEqual(try uses("妳號"), 1)
    }

    func testADecisionComesAfterTheWordsThatWait() throws {
        let path = lime.path
        let queue = try LimeIME.ReplaceableDatabaseQueue { try DatabaseQueue(path: path) }
        let search = LdSearch(queue) { false }
        defer {
            search.close()
            try? queue.close()
        }
        let other = try DatabaseQueue(path: path)
        defer { try? other.close() }
        var decisions = 0
        try other.inTransaction(.immediate) { _ in
            search.learn(["妳號"], isPicked: false, [])
            XCTAssertFalse(search.decide { _ in decisions += 1 })
            XCTAssertEqual(search._waitingForTesting, 1)
            return .rollback
        }
        XCTAssertEqual(decisions, 0)
        XCTAssertTrue(search.decide { _ in decisions += 1 })
        XCTAssertEqual(decisions, 1)
        XCTAssertEqual(try uses("妳號"), 1)
    }

    func testTheEndOfAnInputKeepsTryingWhileWordsWait() throws {
        let other = try DatabaseQueue(path: lime.path)
        defer { try? other.close() }
        let held = DispatchSemaphore(value: 0), released = expectation(description: "the other writer has ended")
        DispatchQueue.global().async {
            try? other.inTransaction(.immediate) { _ in
                held.signal()
                Thread.sleep(forTimeInterval: 10)
                return .rollback
            }
            released.fulfill()
        }
        held.wait()
        let keyboard = SearchServer(db: datasource)
        datasource.learnLdPhrases(["妳號"], isPicked: false, [])
        let done = expectation(description: "the end of the input")
        var written = -1
        keyboard.postFinishInput(trying: 20) {
            written = (try? self.uses("妳號")) ?? -1
            done.fulfill()
        }
        wait(for: [done, released], timeout: 40)
        XCTAssertEqual(written, 1, "written before the keyboard may end")
    }

    func testWordsThatWaitGoToTheNewDatabaseObject() throws {
        try open(lime) { try $0.execute(sql: "DELETE FROM metadata WHERE key='lime_first_start'") }
        let old = try XCTUnwrap(datasource)
        old.learnLdPhrases(["妳號"], isPicked: false, [])
        server.reopenDatabaseFromDisk()
        datasource = try XCTUnwrap(server._datasourceForTesting)
        XCTAssertFalse(datasource === old)
        old.learnLdPhrases(["號妳"], isPicked: false, []) // An older controller still types into the old one.
        XCTAssertTrue(try server.runFirstStart())
        try waitForUses("妳號", 1)
        try waitForUses("號妳", 1)
    }

    /// It passes without the correction too: there the words stay in the closed object.
    func testWordsThatWaitDoNotGoToOtherData() throws {
        try open(lime) { try $0.execute(sql: "DELETE FROM metadata WHERE key='lime_first_start'") }
        datasource.learnLdPhrases(["妳號"], isPicked: false, [])
        try open(lime) { try $0.execute(sql: "INSERT OR REPLACE INTO metadata(key,value) VALUES('generation','12345')") }
        server.reopenDatabaseFromDisk()
        datasource = try XCTUnwrap(server._datasourceForTesting)
        XCTAssertTrue(try server.runFirstStart())
        datasource.finishLdWriting()
        XCTAssertEqual(try uses("妳號"), 0)
    }

    func testLaterWordsWaitBehindABusyPick() throws {
        let path = lime.path
        let queue = try LimeIME.ReplaceableDatabaseQueue { try DatabaseQueue(path: path) }
        let search = LdSearch(queue) { false }
        let lock = NSLock()
        var isBusy = true
        search.raiseScore = { _ in
            try lock.withLock {
                if isBusy { throw DatabaseError(resultCode: .SQLITE_BUSY) }
                return true
            }
        }
        defer {
            search.close()
            try? queue.close()
        }
        XCTAssertFalse(search.learnPick(LdSearch.Pick(table: "phonetic", code: "su3", word: "妳", row: 1), []))
        search.learn(["妳號"], isPicked: false, [])
        XCTAssertEqual(try uses("妳號"), 0)
        XCTAssertEqual(search._waitingForTesting, 2)
        lock.withLock { isBusy = false }
        search.finishWriting()
        XCTAssertEqual(search._waitingForTesting, 0)
        XCTAssertEqual(try uses("妳號"), 1)
    }

    /// It passes without the repair too.
    func testTwoEqualPicksRaiseTheScoreTwice() throws {
        let count = "SELECT userscore FROM ngram WHERE context='@#phonetic/su3' AND word='妳'"
        let before = Int(try rows(count).first ?? "0") ?? 0
        let pick = Mapping(id: 1, code: "su3", word: "妳", score: 0, baseScore: 0,
                           recordType: Mapping.RecordType.exactMatchToCode)
        try datasource.learnPick(pick, tableName: "phonetic", [])
        try datasource.learnPick(pick, tableName: "phonetic", [])
        XCTAssertEqual((Int(try rows(count).first ?? "0") ?? 0) - before, 2)
    }

    /// The thread that gets the keys has nothing to do with the turn of the file.
    func testAKeyDoesNotWaitForAWrite() throws {
        let server = phonetic()
        try pick(server, "su3cl4", "你")
        let has = DispatchSemaphore(value: 0), goOn = DispatchSemaphore(value: 0)
        DispatchQueue.global().async { [lime] in
            let other = try? DatabaseQueue(path: lime.path)
            try? other?.inTransaction(.immediate) { _ in
                has.signal()
                goOn.wait()
                return .commit
            }
            try? other?.close()
        }
        has.wait()
        let start = Date()
        let old = server.newLdSearch("cl4")
        server.endLdInput()
        _ = server.newLdSearch("su3")
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.5)
        let late = expectation(description: "the search for an older key")
        let datasource = datasource!
        DispatchQueue.global().async {
            XCTAssertEqual(datasource.searchLd("cl4", build: true, turn: old)?.count, 0, "nobody needs its list any more")
            late.fulfill()
        }
        goOn.signal()
        wait(for: [late], timeout: 10)
        XCTAssertNotNil(search("su3"), "the next key has its list")
    }

    // MARK: Helpers of the learning

    private func phonetic() -> SearchServer {
        let server = SearchServer(db: datasource)
        server.setTableName("phonetic")
        return server
    }

    /// As the keyboard: the search for these keys, and a pick of the list.
    private func pick(_ server: SearchServer, _ keys: String, _ word: String, fromLimeCore: Bool = true, _ commitText: () -> Void = {}) throws {
        var picked = try XCTUnwrap(search(keys)?.first { $0.word == word }, keys + word)
        XCTAssertNotNil(picked.found)
        if !fromLimeCore { picked.found = nil }
        server.commit(picked, hasKeys: true, commitText)
    }

    /// The learning has its own thread.
    private func waitForUses(_ phrase: String, _ count: Int, line: UInt = #line) throws {
        let end = Date() + 120
        while try uses(phrase) != count, Date() < end { Thread.sleep(forTimeInterval: 0.05) }
        XCTAssertEqual(try uses(phrase), count, phrase, line: line)
    }

    private func uses(_ phrase: String, in other: URL? = nil) throws -> Int {
        let queue = try DatabaseQueue(path: (other ?? lime).path)
        defer { try? queue.close() }
        return try queue.read { try Int.fetchOne($0, sql: "SELECT userscore FROM ngram WHERE context='' AND word=?", arguments: [phrase]) } ?? 0
    }

    // MARK: The order of v0.3.1

    /// Order rule A: with a typed tone, the first character of the table stays first, and the characters that start the first phrases
    /// follow it. The examples have this order in the field "core".
    func testAUsedPhraseAndItsCharacterMoveUp() throws {
        for (i, word) in ["直", "值", "職", "植"].enumerated() { add("56", "5", word, 90 - i) }
        for (code, toneless, word, base) in [("j4", "j", "物", 50), ("j4", "j", "務", 40), ("5j", "5j", "植物", 2), ("5j", "5j", "職務", 1)] {
            add(code, toneless, word, base)
        }
        for keys in ["56j4", "56j4 ", "56j", "56 j4"] {
            XCTAssertEqual(words(keys, build: true).prefix(5), ["植物", "職務", "直", "植", "職"], keys)
        }
        let server = SearchServer(db: datasource)
        server.setTableName("phonetic")
        server.learnRelatedPhraseAndUpdateScore(try XCTUnwrap(find("職務", server, "56j4"))) // as each way to take a candidate
        finish(server)
        XCTAssertEqual(datasource.getMappingByWord("職務", table: "phonetic")?.map(\.score), [1])
        XCTAssertEqual(words("56j4", build: true).prefix(5), ["職務", "植物", "直", "職", "植"])
        XCTAssertEqual(words("5j", build: true).filter { ["直", "值", "職", "植"].contains($0) }, ["直", "值", "職", "植"],
                       "without a tone, the characters keep the order of the table")
    }

    /// Issue 450: without 智慧組詞, a space that says nothing changes nothing, as in LIME 6.1.39.
    func testWithoutPhrasesASpaceThatSaysNothingChangesNothing() throws {
        for (i, word) in ["直", "值", "職", "植"].enumerated() { add("56", "5", word, 90 - i) }
        for (code, toneless, word, base) in [("j4", "j", "物", 50), ("j4", "j", "務", 40), ("5j", "5j", "植物", 2), ("5j", "5j", "職務", 1)] {
            add(code, toneless, word, base)
        }
        XCTAssertEqual(words("56 j4", build: false).prefix(5), ["植物", "職務", "植", "職", "直"])
        XCTAssertEqual(words("sucl ", build: false), words("sucl", build: false))
        let server = SearchServer(db: datasource)
        server.setTableName("phonetic")
        server.smartChineseInput = false
        let pick = try XCTUnwrap(find("植物", server, "56 j4"))
        XCTAssertEqual(server.getRealCodeLength(mapping: pick, composing: "56 j4"), 5, "with the space")
    }

    /// Order rule B: a phrase that the table has can be first before all keys of its last syllable are there.
    func testAnUnfinishedPhraseOfTheTableIsFirst() throws {
        XCTAssertEqual(words("su3c", build: false).prefix(2), ["你好", "你"])
        var other = row("sc", "sc", "你好") // The table can have a short code too, and its row can be the first one.
        other["score"] = 9
        XCTAssertGreaterThan(datasource.addRecord("phonetic", other), 0)
        let server = SearchServer(db: datasource)
        server.setTableName("phonetic")
        let pick = inBackground { server.getMappingByCode("su3c") }[1]
        XCTAssertEqual(pick.word, "你好")
        XCTAssertTrue(pick.isPartialMatchToCodeRecord, "the keyboard selects it")
        XCTAssertEqual(server.getRealCodeLength(mapping: pick, composing: "su3c"), 4, "a pick takes all keys")
        server.learnRelatedPhraseAndUpdateScore(pick)
        finish(server)
        XCTAssertEqual(try places(), ["su3cl3 你好 4", "su6 尼 2"], "it counts for the row with all keys")
    }

    /// A typed tone ends the syllable. So no phrase is unfinished after it, and a Space has nothing to do.
    func testASpaceAfterATypedToneChangesNothing() {
        add("2u4", "2u", "地", 50)
        add("2u6", "2u", "提", 40)
        for keys in ["su3", "su3cl3", "su3c4", "2u4", "2u7", "su32u7"] {
            let list = words(keys, build: true)
            XCTAssertFalse(list.isEmpty, keys)
            XCTAssertEqual(words(keys + " ", build: true), list, keys)
        }
        XCTAssertFalse(words("su3c4", build: true).contains("你好"), "好 has another tone")
        XCTAssertTrue(words("su3c", build: true).contains("你好"))
    }

    private func add(_ code: String, _ toneless: String, _ word: String, _ base: Int, line: UInt = #line) {
        var one = row(code, toneless, word)
        one["basescore"] = base
        XCTAssertGreaterThan(datasource.addRecord("phonetic", one), 0, line: line)
    }

    private func words(_ keys: String, build: Bool) -> [String] {
        let datasource = datasource!
        return (inBackground { datasource.searchLd(keys, build: build, turn: datasource.newLdSearch(keys)) } ?? []).map(\.word)
    }

    /// An import needs the first start again. The user goes on typing, and the end of it brings a new session.
    func testAfterAnImportTheSearchGoesOn() throws {
        XCTAssertNotNil(search("sucl"))
        XCTAssertTrue(datasource._hasLdSessionForTesting)
        try open(lime) { try FirstStart.runAgain(in: $0) }
        XCTAssertNotNil(search("sucl"))
        XCTAssertTrue(try server.runFirstStart())
        XCTAssertNotNil(search("sucl"))
    }

    // MARK: Predictions from an unfinished last code

    /// 去哪 while 哪 has only its first keys, with real codes. Backspace gives the same list again.
    func testEveryInputMethodPredictsFromAnUnfinishedLastCode() throws {
        try addGoWhere()
        let server = phonetic()
        for (table, keys) in Self.goWhere {
            datasource.setTableName(table)
            let list = try XCTUnwrap(search(keys), keys)
            let found = try XCTUnwrap(list.first { $0.word == "去哪" }, keys + " \(list.map(\.word))")
            XCTAssertNotEqual(try XCTUnwrap(found.found).flags & LimeLd.unfinished, 0, keys)
            XCTAssertEqual(server.getRealCodeLength(mapping: found, composing: keys), keys.count, keys)
            XCTAssertEqual(found.readings?.last, "", "the user did not type all keys of 哪: \(keys) \(found.found!)")
            XCTAssertFalse(try XCTUnwrap(search(String(keys.dropLast()))).isEmpty, keys)
            XCTAssertEqual(search(keys)?.map(\.word), list.map(\.word), "Backspace and again: " + keys)
        }
    }

    /// A pick counts the phrase, and no row of a table. Each other input method then knows it.
    func testAPickOfAPredictionIsLearnedForEveryInputMethod() throws {
        try addGoWhere()
        try addGoThere()
        let server = phonetic()
        let before = try learned()
        // lime-core has only the model for the first pick, so LIME counts its first character, as for each phrase that LIME 6 built.
        let start = "@#dayi/f;|去"
        var count = 0
        for (table, keys) in Self.goWhere {
            server.setTableName(table)
            // The first result only confirms the order, so lime-core does not count it.
            datasource.setTableName(table)
            count += search(keys)?.first?.word == "去哪" ? 0 : 1
            try pickAsTheKeyboard(server, keys, "去哪")
            try waitForUses("去哪", count)
            XCTAssertEqual(try learned(until: start), before.union([start, "|去哪"]), "no place for 去哪: " + keys)
        }
        datasource.setTableName("cj")
        let found = try XCTUnwrap(search("gir")?.first { $0.word == "去哪" }?.found)
        XCTAssertNotEqual(found.sources & LimeLd.learned, 0)
    }

    /// The table has the word with another code. This row is not the prediction, so its place does not count.
    func testAPredictionNeverCountsAPlaceOfAnotherRow() throws {
        try addGoWhere()
        XCTAssertGreaterThan(datasource.addRecord("dayi", ["code": "zz", "word": "去哪", "score": 0, "basescore": 1]), 0)
        try addGoThere()
        let server = phonetic()
        server.setTableName("dayi")
        datasource.setTableName("dayi")
        let before = try learned()
        var count = 0
        for _ in 0..<3 {
            // The first result only confirms the order, so lime-core does not count it.
            count += search("f;o")?.first?.word == "去哪" ? 0 : 1
            try pickAsTheKeyboard(server, "f;o", "去哪")
            try waitForUses("去哪", count)
        }
        XCTAssertEqual(try learned(), before.union(["@#dayi/f;|去", "|去哪"]))
    }

    private static let goWhere = [("dayi", "f;o"), ("phonetic", "fm4s"), ("phonetic", "fms"), ("cj", "gir"), ("array", "rx;")]

    /// The words of the model, and the rows of each table.
    /// 去那 comes before 去哪, so that a pick of 去哪 is no pick of the first result.
    private func addGoThere() throws {
        try open(lime) { try $0.execute(sql: "INSERT INTO ngram(context,word,basescore) VALUES('','那',-2.5),('','去那',-1)") }
        XCTAssertGreaterThan(datasource.addRecord("dayi", ["code": "obp", "word": "那", "score": 0, "basescore": 1]), 0)
    }

    private func addGoWhere() throws {
        try open(lime) { try $0.execute(sql: "INSERT INTO ngram(context,word,basescore) VALUES('','去',-2.3),('','哪',-3.2),('','去哪',-3.4)") }
        for (table, code, word) in [("dayi", "f;", "去"), ("dayi", "obp", "哪"), ("cj", "gi", "去"), ("cj", "rsql", "哪"), ("array", "rx", "去"),
                                    ("array", ";g", "哪"), ("phonetic", "fm4", "去"), ("phonetic", "s83", "哪")] {
            var one: [String: Any?] = ["code": code, "word": word, "score": 0, "basescore": 1]
            if table == "phonetic" { one["code3r"] = String(code.dropLast()) }
            XCTAssertGreaterThan(datasource.addRecord(table, one), 0, table + code)
        }
    }

    /// The commit and the learning of the keyboard, and the end of the input.
    private func pickAsTheKeyboard(_ server: SearchServer, _ keys: String, _ word: String) throws {
        let picked = try XCTUnwrap(search(keys)?.first { $0.word == word }, keys)
        server.commit(picked, hasKeys: true) {}
        server.learnRelatedPhraseAndUpdateScore(picked)
        server.endLdInput()
        server.postFinishInput()
    }

    /// All that the user taught, as `context|word`: a phrase has no context, and a place in a list has one.
    private func learned(until place: String? = nil) throws -> Set<String> {
        let end = Date() + 10 // The place comes on the thread of the learning.
        Thread.sleep(forTimeInterval: 0.5)
        while let place, Date() < end, try !rows("SELECT context||'|'||word FROM ngram WHERE userscore>0").contains(place) { Thread.sleep(forTimeInterval: 0.1) }
        return Set(try rows("SELECT context||'|'||word FROM ngram WHERE userscore>0"))
    }

    // MARK: The time and the memory

    /// It measures and checks nothing but that there is a list. The numbers are in the log with "LdSearchTime". The other tests use the real
    /// model if a complete lime.db with 注音 is in Documents of the app, with the name ld_measure_model.db.
    func testTimeOfOneKey() throws {
        let datasource = try XCTUnwrap(datasource)
        var number = 0
        measure("a change of a small table and the whole search") {
            number += 1
            _ = datasource.addRecord("phonetic", row("zz\(number)", "zz\(number)", "測"))
            XCTAssertNotNil(search("sucl"))
        }
    }

    /// It types whole sentences, key by key, into the real 注音連打 table. It checks nothing but that there is a
    /// list for each key. The last input has 200 keys, and lime-core ignores all later ones. See `testTimeOfOneKey` for the model. The
    /// memory inside the keyboard needs the build with LD_MEASURE (LIME7.md).
    func testTimeOfALongInput() throws {
        server.importZippedDb(sourceDbFile: shipped.deletingLastPathComponent().appendingPathComponent("phoneticcomplete.zip"), tableName: "phonetic")
        XCTAssertGreaterThan(datasource.countRecords("phonetic", nil, nil), 90_000)
        let real = URL.documentsDirectory.appendingPathComponent("ld_measure_model.db")
        let hasReal = FileManager.default.fileExists(atPath: real.path)
        NSLog("LdSearchTime %@, %ld processors", hasReal ? "with the real model" : "with a made-up model", ProcessInfo.processInfo.activeProcessorCount)
        let table = try DatabaseQueue(path: lime.path)
        try table.write { try $0.execute(sql: "CREATE INDEX IF NOT EXISTS phonetic_idx_code3r ON phonetic(code3r)") }
        for tones in [false, true] {
            var inputs = try ["今天天氣很好我們去公園散步", "台灣的夏天又熱又潮濕", "公司決定下個月搬到新的辦公室"].map { try keys(table, $0, tones: tones) }
            var all = ""
            while all.count < 200 { all += inputs.joined() }
            inputs.append(String(all.prefix(200)))
            for input in inputs {
                for quick in [false, true] { try measureInput(table, hasReal ? real : lime, input, tones: tones, quick: quick) }
            }
        }
        try table.close()
    }

    /// The first keys of 1,000 phrases of the real table, with and without 快拼, and with 10,000 learned phrases. LIME7.md. Without the real model with the index, the log says so, and the numbers are no answer.
    func testTimeOfShortCodes() throws {
        server.importZippedDb(sourceDbFile: shipped.deletingLastPathComponent().appendingPathComponent("phoneticcomplete.zip"), tableName: "phonetic")
        let real = URL.documentsDirectory.appendingPathComponent("ld_measure_model.db")
        let hasReal = FileManager.default.fileExists(atPath: real.path)
        NSLog("LdSearchTime %@", hasReal ? "with the real model" : "with a made-up model")
        let table = try DatabaseQueue(path: lime.path)
        defer { try? table.close() }
        try table.write { try $0.execute(sql: "CREATE INDEX IF NOT EXISTS phonetic_idx_code3r ON phonetic(code3r)") }
        let (codes, phrases) = try table.read { db in
            (try String.fetchAll(db, sql: """
                SELECT DISTINCT code FROM phonetic WHERE length(word) BETWEEN 2 AND 4 AND length(code)=length(word) AND code NOT GLOB '*[3467 ]*'
                ORDER BY code LIMIT 1000
                """),
             try String.fetchAll(db, sql: "SELECT DISTINCT word FROM phonetic WHERE length(word) BETWEEN 2 AND 4 ORDER BY word LIMIT 10000"))
        }
        XCTAssertFalse(codes.isEmpty)
        let many = folder.appendingPathComponent("many.db")
        try datasource.whileClosed { try FileManager.default.copyItem(at: hasReal ? real : lime, to: many) }
        try open(many) { db in
            for phrase in phrases { try db.execute(sql: "INSERT OR IGNORE INTO ngram(context,word,userscore) VALUES('',?,1)", arguments: [phrase]) }
        }
        for (name, file) in [("few", hasReal ? real : lime), ("\(phrases.count)", many)] {
            for quick in [false, true] {
                let before = memory()
                let session = try session(file, quick: quick)
                var times: [Double] = []
                for code in codes {
                    let start = DispatchTime.now().uptimeNanoseconds
                    _ = try session.search(code)
                    times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
                }
                let first = times[0], full = memory()
                times.sort()
                NSLog("LdSearchTime 快拼 %@, %@ learned phrases, %ld codes: first search %.2f ms, middle %.2f, 95%% %.2f, slowest %.2f ms; memory %lld KB",
                      "\(session.quick)", name, times.count, first, times[times.count / 2], times[times.count * 95 / 100], times[times.count - 1], (full - before) / 1024)
                session.close()
            }
        }
    }

    /// How much later the first list of an input comes if the last input is still written: `LimeLearn.fileTurn`. See `testTimeOfOneKey` for
    /// the model.
    func testTimeOfTheFirstListDuringAWrite() throws {
        server.importZippedDb(sourceDbFile: shipped.deletingLastPathComponent().appendingPathComponent("phoneticcomplete.zip"), tableName: "phonetic")
        XCTAssertGreaterThan(datasource.countRecords("phonetic", nil, nil), 90_000)
        let real = URL.documentsDirectory.appendingPathComponent("ld_measure_model.db")
        let hasReal = FileManager.default.fileExists(atPath: real.path)
        NSLog("LdSearchTime %@", hasReal ? "with the real model" : "with a made-up model")
        // A table without learned words and with right toneless codes needs no first start.
        if try datasource.needsFirstStart() { XCTAssertTrue(try server.runFirstStart()) }
        datasource = try XCTUnwrap(server._datasourceForTesting)
        datasource.setTableName("phonetic")
        let server = phonetic(), old = try uses("你好"), rounds = 100
        var times: [Bool: [Double]] = [:]
        for round in 0..<rounds * 2 {
            let writes = round % 2 == 1
            try pick(server, "su3cl3", "你")
            try pick(server, "cl3", "好")
            server.endLdInput()
            if !writes { datasource.finishLdWriting() }
            let start = DispatchTime.now().uptimeNanoseconds
            XCTAssertNotNil(search("s"))
            times[writes, default: []].append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
            server.endLdInput()
            datasource.finishLdWriting()
        }
        for writes in [false, true] {
            let sorted = times[writes]!.sorted()
            NSLog("LdSearchTime the first list %@: middle %.2f ms, 95%% %.2f, slowest %.2f ms", writes ? "during a write" : "after the write",
                  sorted[rounds / 2], sorted[rounds * 95 / 100], sorted[rounds - 1])
        }
        XCTAssertEqual(try uses("你好"), old + rounds * 2, "each input is written")
    }

    private func measureInput(_ table: DatabaseQueue, _ file: URL, _ input: String, tones: Bool, quick: Bool) throws {
        var times: [Double] = []
        let before = memory()
        let session = try session(file, quick: quick)
        func time(_ keys: String) throws -> Double {
            let start = DispatchTime.now().uptimeNanoseconds, found = try session.search(keys)
            defer { XCTAssertEqual(found?.isEmpty, false, "key \(keys.count)") }
            return Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
        }
        for count in 1...input.count {
            times.append(try time(String(input.prefix(count))))
        }
        let full = memory()
        session.tableChanged()
        let again = try time(input)
        session.freeMemory()
        let slowest = times.max()!
        NSLog("LdSearchTime %ld keys %@ tones, 快拼 %@: middle %.2f ms, slowest %.2f ms at key %ld", input.count, tones ? "with" : "without", "\(session.quick)",
              times.sorted()[times.count / 2], slowest, times.firstIndex(of: slowest)! + 1)
        NSLog("LdSearchTime   all keys again %.2f ms; memory %lld KB, after the end of the input %lld KB",
              again, (full - before) / 1024, (memory() - before) / 1024)
        session.close()
    }

    /// The most frequent reading of each character, as the user types it. The first tone is a Space.
    private func keys(_ table: DatabaseQueue, _ sentence: String, tones: Bool) throws -> String {
        try sentence.map { word -> String in
            let code = try XCTUnwrap(table.read {
                try String.fetchOne($0, sql: "SELECT code FROM phonetic WHERE word=? AND code<>'' ORDER BY basescore DESC, _id LIMIT 1", arguments: [String(word)])
            }).trimmingCharacters(in: .whitespaces)
            let bare = code.filter { !"3467 ".contains($0) }
            return tones ? (bare == code ? bare + " " : code) : bare
        }.joined()
    }

    /// What iOS counts for the limit of a keyboard
    private func memory() -> Int64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Int64(info.phys_footprint) : 0
    }

    private func measure(_ what: String, _ work: () throws -> Void) rethrows {
        var times: [Double] = []
        for _ in 0..<50 {
            let start = DispatchTime.now().uptimeNanoseconds
            try work()
            times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
        }
        times.sort()
        NSLog("LdSearchTime %@: middle %.2f ms, slowest %.2f ms", what, times[times.count / 2], times[times.count - 1])
    }

    // MARK: Helpers

    private func fill(_ db: Database) throws {
        try db.execute(sql: """
            INSERT INTO phonetic(code,code3r,word,score,basescore) VALUES('su3','su','妳',0,30),('su3','su','你',0,50),('su6','su','尼',2,0),
                ('cl3','cl','好',0,40),('cl4','cl','號',0,20),('ru2','ru','𠮷',0,0),('su3cl3','sucl','你好',3,0)
            """)
    }

    private func makeSupplied() throws {
        try makeSuppliedDatabase(supplied, words: [("", "你", -2.2), ("", "妳", -3.1), ("", "尼", -4), ("", "好", -2.5), ("", "號", -3.5), ("", "你好", -3.7),
            ("你", "號", -4), ("妳", "號", -4)]) // 智慧組詞 joins characters only if the model has the pair.
    }

    private func open(_ file: URL, _ work: (Database) throws -> Void) throws {
        let queue = try DatabaseQueue(path: file.path)
        try queue.write(work)
        try queue.close()
    }

    private func row(_ code: String, _ toneless: String, _ word: String) -> [String: Any?] {
        ["code": code, "code3r": toneless, "word": word, "score": 0, "basescore": 1]
    }

    private func session(_ file: URL, quick: Bool = false, sort: Bool = true) throws -> LimeLd {
        try LimeLd(database: file, table: "phonetic", keyboard: .standard, build: true, quick: quick, sort: sort, near: false)
    }

    /// The keyboard never searches on the main thread.
    private func inBackground<T>(_ work: @escaping () -> T) -> T {
        var result: T?
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInteractive).async {
            result = work()
            done.signal()
        }
        done.wait()
        return result!
    }

    private func search(_ keys: String) -> [Mapping]? {
        let datasource = datasource!
        return inBackground { datasource.searchLd(keys, build: true, turn: datasource.newLdSearch(keys)) }
    }

    private func assertNilAtOnce(line: UInt = #line) {
        let start = Date()
        XCTAssertNil(search("sucl"), line: line)
        XCTAssertLessThan(Date().timeIntervalSince(start), 1, line: line)
    }
}
