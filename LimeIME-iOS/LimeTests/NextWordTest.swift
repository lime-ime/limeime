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

/// The words after a commit from lime-core. NextWordTest.java has the same tests for Android, with the same file of expected results.
/// See LIME7.md.
final class NextWordTest: XCTestCase {
    // The test target compiles Shared as well. Without these names the tests would mix two copies.
    private typealias DBServer = LimeIME.DBServer
    private typealias FirstStart = LimeIME.FirstStart
    private typealias LimeDB = LimeIME.LimeDB
    private typealias Mapping = LimeIME.Mapping
    private typealias NextWords = LimeIME.NextWords
    private typealias SearchServer = LimeIME.SearchServer
    private typealias SuppliedDatabase = LimeIME.SuppliedDatabase

    private let repository = RepositoryFiles.root
    private var folder: URL!
    private var server: DBServer!
    private var datasource: LimeDB!
    private var search: SearchServer!
    private var oldSupplied: URL?
    private var lime: URL { folder.appendingPathComponent("lime.db") }
    private var supplied: URL { folder.appendingPathComponent("supplied.db") }

    override func setUpWithError() throws {
        waitForFirstStarts()
        oldSupplied = SuppliedDatabase.url
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("next-word-𠮷-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: repository.appendingPathComponent("Database/lime.db"), to: lime)
        let related = try cases("related"), removed = try cases("removed")
        try change(lime) { db in
            for row in related {
                try db.execute(sql: "DELETE FROM related WHERE pword=? AND cword=?", arguments: [row[1], row[2]])
                try db.execute(sql: "INSERT INTO related(pword,cword,score,basescore) VALUES(?,?,?,?)", arguments: [row[1], row[2], Int(row[3]), Int(row[4])])
            }
            for i in 0..<20 { try db.execute(sql: "INSERT INTO related(pword,cword,score,basescore) VALUES('ㄅ',?,?,0)", arguments: ["字\(i)", 100 - i]) }
        }
        try makeSuppliedDatabase(supplied, words: try cases("model").map { ($0[1] == "-" ? "" : $0[1], $0[2], try XCTUnwrap(Double($0[3]))) })
        SuppliedDatabase.url = supplied
        server = DBServer(_testDatabaseDirectory: folder)
        datasource = try XCTUnwrap(server._datasourceForTesting)
        XCTAssertTrue(try server.runFirstStart())
        try datasource.whileClosed {
            try change(lime) { db in
                for row in removed { try db.execute(sql: "INSERT INTO ngram(context,word,customorder) VALUES('@x',?,-2)", arguments: [row[1]]) }
            }
        }
        search = SearchServer(db: datasource)
    }

    override func tearDownWithError() throws {
        waitForFirstStarts()
        SuppliedDatabase.url = oldSupplied
        search = nil
        datasource = nil
        server = nil
        try FileManager.default.removeItem(at: folder)
    }

    /// The learned pairs come first, then the own ones, then the model. Removed phrases and supplied pairs do not come.
    func testTheWordsAreTheExpectedOnes() throws {
        let cases = try cases("words")
        XCTAssertEqual(cases.count, 9)
        for fields in cases {
            XCTAssertEqual(text(words(fields[3], after: fields[2])), fields[4], fields[1])
            XCTAssertEqual(text(words(fields[3], after: fields[2], all: true)), fields[4], fields[1])
        }
        let first = try XCTUnwrap(words("中華", after: "大中華").first)
        XCTAssertTrue(first.isRelatedPhraseRecord)
        XCTAssertEqual(first.pword, "大中華")
        XCTAssertEqual(first.code, "")
    }

    func testTheTextBeforeTheCursorIsTheOriginalOne() throws {
        let cases = try cases("before")
        XCTAssertEqual(cases.count, 7)
        for fields in cases {
            let commits = fields[4].split(separator: " ").map { commit -> NextWords.Commit in
                let parts = commit.split(separator: ">").map(String.init)
                return NextWords.Commit(word: parts[0], shown: parts[1])
            }
            XCTAssertEqual(NextWords.textBefore(fields[3] == "-" ? "" : fields[3], commits, isConverted: fields[2] == "1"), fields[5], fields[1])
        }
        XCTAssertEqual(NextWords.textBefore(nil, [NextWords.Commit(word: "中華", shown: "中華")], isConverted: false), "中華", "no text at all")
    }

    func testAPasswordFieldAndTheOptionGiveNothing() {
        let search = search!, commits = [NextWords.Commit(word: "中華", shown: "中華")]
        func list(isPrivate: Bool) -> String {
            text(inBackground { search.getRelatedByWord("中華", field: "大中華", isPrivate: isPrivate, commits: commits, isConverted: false, getAllRecords: true) })
        }
        XCTAssertEqual(list(isPrivate: true), "-")
        XCTAssertEqual(list(isPrivate: false), text(words("中華", after: "大中華")))
        search.similiarEnable = false
        XCTAssertEqual(list(isPrivate: false), "-")
        XCTAssertEqual(text(words("中華", after: "中華", all: true)), "-")
    }

    /// After an update from LIME 6, no supplied row may look like a pair of the user. The first start removes them, also those of the file.
    func testTheSuppliedPairsAreKnown() throws {
        let rows = try DatabaseQueue(path: repository.appendingPathComponent("Database/lime.db").path).read {
            try Row.fetchAll($0, sql: "SELECT pword,cword,basescore FROM related WHERE cword<>''").map { ($0[0] as String, $0[1] as String, $0[2] as Int) }
        }
        XCTAssertGreaterThan(rows.count, 90_000)
        XCTAssertEqual(rows.filter { !NextWords.Supplied.has($0.0, $0.1, $0.2) }.map { "\($0)" }, [])
        XCTAssertTrue(NextWords.Supplied.has("電", "信", 233), "the number of an earlier release")
        XCTAssertFalse(NextWords.Supplied.has("電", "信", 234), "another number")
        XCTAssertLessThan(datasource.countRecords("related", nil, nil), 100, "only those of the user")
    }

    /// A pick counts in the pairs of lime-core, and the next list has it. The table of LIME 6 does not change any more. A later first start
    /// counts nothing two times.
    func testALearnedPairIsThereAtOnce() throws {
        XCTAssertEqual(start("中華", 3), "料理 隊 飯店")
        for i in 1...3 { XCTAssertEqual(datasource.addOrUpdateRelatedPhraseRecord("中華", "小吃"), i) }
        XCTAssertEqual(start("中華", 4), "料理 小吃 隊 飯店")
        XCTAssertEqual(datasource.addOrUpdateRelatedPhraseRecord("3C", "小吃"), 1)
        XCTAssertEqual(text(words("3C", after: "買3C")), "產品 小吃 賣場")
        let uses = "SELECT CAST(userscore AS TEXT) FROM ngram WHERE context='中華' AND word='小吃'"
        try datasource.whileClosed {
            XCTAssertEqual(try column(lime, uses), "3")
            XCTAssertEqual(try column(lime, "SELECT CAST(count(*) AS TEXT) FROM related WHERE cword='小吃'"), "0")
            try change(lime) { try FirstStart.runAgain(in: $0) }
        }
        XCTAssertTrue(try server.runFirstStart())
        try datasource.whileClosed { XCTAssertEqual(try column(lime, uses), "3") }
    }

    /// What the user made in LIME 6 without a score, and with a number of LIME for another pair
    func testThePairsOfLime6NeedNoRowOfTheOldTable() throws {
        XCTAssertEqual(start("電", 1), "燈泡")
        try datasource.whileClosed { try change(lime) { try $0.execute(sql: "DELETE FROM related") } }
        XCTAssertEqual(text(words("中華", after: "中華", all: true)), "料理 隊 飯店 一番 電信 民國 山 人")
        XCTAssertEqual(start("電", 1), "燈泡")
        XCTAssertEqual(text(words("3C", after: "買3C")), "產品 賣場")
    }

    func testThePageShowsThePairsOfLimeCore() throws {
        func page(_ count: Int, _ offset: Int) -> [String] {
            datasource.searchRelatedForManagement("中華", count, offset).map { "\($0.parentWord)\($0.childWord)\($0.score)" }
        }
        XCTAssertEqual(page(0, 0), ["中華料理4", "中華隊2", "中華飯店1", "中華一番0"])
        XCTAssertEqual(page(2, 1), ["中華隊2", "中華飯店1"], "the second page starts after the first pair")
        XCTAssertEqual(datasource.countRelatedForManagement("中華"), 4)
        XCTAssertThrowsError(try datasource.performEditorMutation(.addRelated(parentWord: "中華", childWord: "隊")), "it is there")
        XCTAssertThrowsError(try datasource.performEditorMutation(.addRelated(parentWord: "中華", childWord: "@隊")), "no text for a pair")
        XCTAssertEqual(page(0, 0).count, 4)
        _ = try datasource.performEditorMutation(.addRelated(parentWord: "3C店", childWord: "隊"))
        XCTAssertEqual(datasource.searchRelatedForManagement("店", 0, 0).map(\.childWord), ["隊"], "lime-core takes the Chinese characters at the end")
    }

    /// The file has the form of LIME 6. An import of it brings a deleted pair back.
    func testAnExportHasThePairsAndAnImportBringsADeletedOneBack() throws {
        let file = folder.appendingPathComponent("pairs.txt")
        XCTAssertTrue(datasource.exportTxtTable("related", targetFile: file))
        let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
        for line in ["中華|料理|0|4", "中華|一番|0|0", "3C|產品|0|2"] { XCTAssertTrue(lines.contains(line), line) }
        try delete("中華", "料理")
        try delete("中華", "民國")
        XCTAssertEqual(start("中華", 1), "隊")
        try datasource.importTxtFile(at: file.path, tableName: "related")
        XCTAssertTrue(try server.runFirstStart())
        XCTAssertEqual(text(words("中華", after: "中華", all: true)), "料理 隊 飯店 一番 電信 山 人", "民國 is not in the file")
    }

    func testALongListHasTheMarkForMore() {
        let some = words("ㄅ", after: "ㄅ"), all = words("ㄅ", after: "ㄅ", all: true)
        XCTAssertEqual(some.count, 16)
        XCTAssertEqual(some.last?.isHasMoreMarkRecord, true)
        XCTAssertEqual(all.count, 20)
        XCTAssertEqual(all.first?.word, "字0")
        XCTAssertEqual(text(Array(some.prefix(15))), text(Array(all.prefix(15))))
    }

    /// Before the first start and without a model, the list is the one of the table.
    func testOtherwiseTheListIsTheOneOfTheTable() throws {
        let table = text(search.getRelatedByWord("中華")), withModel = text(words("中華", after: "中華"))
        XCTAssertNotEqual(withModel, table)
        SuppliedDatabase.url = repository.appendingPathComponent("Database/lime.db")
        XCTAssertEqual(text(words("中華", after: "中華")), table, "a build without the model")
        try delete("中華", "料理")
        try datasource.whileClosed { XCTAssertEqual(try column(lime, "SELECT second FROM pair_decision WHERE removed=1"), "", "as in LIME 6") }
        SuppliedDatabase.url = supplied
        try datasource.whileClosed { try change(lime) { try FirstStart.runAgain(in: $0) } }
        XCTAssertEqual(text(words("中華", after: "中華")), text(search.getRelatedByWord("中華")), "the first start is necessary")
        XCTAssertTrue(try server.runFirstStart())
        XCTAssertEqual(text(words("中華", after: "中華")), withModel)
    }

    /// The files are closed for the copy, and the next call opens them again.
    func testAReplacedDatabaseIsReadAgain() throws {
        XCTAssertEqual(start("中華", 3), "料理 隊 飯店")
        let datasource = datasource!
        try datasource.whileClosed {
            try change(lime) { try $0.execute(sql: "UPDATE ngram SET userscore=9 WHERE context='中華' AND word='飯店'") }
            XCTAssertNil(inBackground { datasource.nextWords(after: "中華", word: "中華", limit: 15) }, "nobody may open the files now")
        }
        XCTAssertEqual(start("中華", 3), "飯店 料理 隊")
    }

    /// The model still has the word, and `ngram` the uses of the learned pair. The list of deleted pairs is in lime.db, so a backup has it.
    func testADeletedPairStaysAwayUntilTheUserWantsItAgain() throws {
        let before = Int(Date().timeIntervalSince1970) - 1_577_836_800
        try delete("中華", "民國")
        try delete("中華", "料理")
        let after = Int(Date().timeIntervalSince1970) - 1_577_836_800
        let without = "隊 飯店 一番 電信 山 人"
        XCTAssertEqual(start("中華", 6), without)
        XCTAssertEqual(text(words("中華", after: "大中華", all: true)), "電視網 " + without, "a longer text")
        try datasource.whileClosed {
            XCTAssertEqual(try column(lime, "SELECT second FROM pair_decision WHERE first='中華' AND removed=1 ORDER BY second"), "料理 民國")
            XCTAssertEqual(try column(lime, "SELECT CAST(count(*) AS TEXT) FROM pair_decision WHERE removed=1 AND time BETWEEN \(before) AND \(after)"), "2", "in seconds since 2020")
            // 連打 uses the marks and the rows of this file.
            XCTAssertEqual(try column(lime, "SELECT word FROM ngram WHERE customorder=-2 ORDER BY word"), "影院 電話")
            XCTAssertEqual(try column(lime, "SELECT CAST(userscore AS TEXT) FROM ngram WHERE context='中華' AND word='料理'"), "4")
            try change(lime) { try FirstStart.runAgain(in: $0) } // as after a restore
        }
        XCTAssertTrue(try server.runFirstStart())
        XCTAssertEqual(text(words("中華", after: "中華", all: true)), without)

        _ = try datasource.performEditorMutation(.addRelated(parentWord: "中華", childWord: "民國"))
        XCTAssertEqual(text(words("中華", after: "中華", all: true)), "隊 飯店 民國 一番 電信 山 人", "added on the page")
        XCTAssertEqual(datasource.addOrUpdateRelatedPhraseRecord("中華", "料理"), 4, "a use of a deleted pair does not count")
        XCTAssertEqual(text(words("中華", after: "中華", all: true)), "隊 飯店 民國 一番 電信 山 人", "a pick does not bring it back")
        _ = try datasource.performEditorMutation(.addRelated(parentWord: "中華", childWord: "料理"))
        XCTAssertEqual(text(words("中華", after: "中華", all: true)), "料理 隊 飯店 民國 一番 電信 山 人", "added again, with its uses from before")

        _ = try datasource.performEditorMutation(.updateRelated(id: 0, old: pair("中華", "飯店"), parentWord: "中華", childWord: "飯館"))
        XCTAssertEqual(text(words("中華", after: "中華", all: true)), "料理 隊 飯館 民國 一番 電信 山 人", "changed on the page, with its uses")
        try datasource.whileClosed { XCTAssertEqual(try column(lime, "SELECT second FROM pair_decision WHERE removed=1"), "飯店") }
    }

    /// A learned pair with a longer first word stays. A pair that is not Chinese works too.
    func testADeletedPairHidesNoLongerPairOfTheUser() throws {
        XCTAssertEqual(datasource.addOrUpdateRelatedPhraseRecord("大中華", "民國"), 1)
        try delete("中華", "民國")
        try delete("3C", "產品")
        XCTAssertEqual(text(words("中華", after: "中華", all: true)), "料理 隊 飯店 一番 電信 山 人")
        XCTAssertTrue(words("中華", after: "大中華", all: true).contains { $0.word == "民國" })
        XCTAssertEqual(text(words("3C", after: "3C", all: true)), "賣場")
    }

    /// Only for the log. The user waits for this after each commit. The time with the real model is what counts.
    func testOneCallWritesItsTimeIntoTheLog() {
        let search = search!
        for before in ["中華", "一二三四五六中華"] {
            var count = 0
            var times = inBackground {
                (0..<100).map { _ -> Double in
                    let start = DispatchTime.now().uptimeNanoseconds
                    count += search.getRelatedByWord("中華", after: before, getAllRecords: true).count
                    return Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
                }
            }
            XCTAssertEqual(count, 800)
            let first = times[0]
            times.sort()
            NSLog("NextWordTime %ld characters: first %.2f ms, middle %.2f ms, slowest %.2f ms", before.count, first, times[50], times[99])
        }
    }

    /// 腦 after 電 is the word 電腦, and no word that follows. The rule is the one of `uses::picked` in lime-core.
    func testThePickOfAnEndingCountsTheCompleteWord() throws {
        let list = words("電", after: "電", all: true)
        let ending = try XCTUnwrap(list.first { $0.word == "腦" }), following = try XCTUnwrap(list.first { $0.word == "的" })
        XCTAssertTrue(ending.isEnding)
        XCTAssertFalse(following.isEnding)
        func uses(_ context: String, _ word: String) throws -> String {
            try column(lime, "SELECT CAST(coalesce(sum(userscore),0) AS TEXT) FROM ngram WHERE context='\(context)' AND word='\(word)'")
        }
        func wait(for number: String) throws {
            let end = Date().addingTimeInterval(20)
            while try uses("", "電腦") != number, Date() < end { Thread.sleep(forTimeInterval: 0.05) }
            XCTAssertEqual(try uses("", "電腦"), number)
        }
        search.commit(ending, hasKeys: false) {}
        try wait(for: "1")
        search.commit(ending, hasKeys: false, isFirst: true) {} // It only confirms the order.
        search.commit(following, hasKeys: false) {}
        search.commit(ending, hasKeys: false) {}
        try wait(for: "2")
        XCTAssertEqual(try uses("", "電的"), "0")
        XCTAssertEqual(try uses("電", "腦"), "0")
        XCTAssertEqual(words("電", after: "電", all: true).first { $0.word == "腦" }?.isOfUser, true)
    }

    // MARK: Helpers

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

    /// × on a related word, in the keyboard: only for a pair of the user that the model does not have. Adding the pair again brings it back.
    func testTheKeyboardRemovesAPairOfTheUser() throws {
        let datasource = datasource!
        func add(_ second: String) throws {
            _ = try inBackground { Result { try datasource.performEditorMutation(.addRelated(parentWord: "中華", childWord: second)) } }.get()
        }
        func pair(_ second: String) -> Mapping? { words("中華", after: "中華", all: true).first { $0.word == second } }
        func canRemove(_ candidate: Mapping) -> Bool { inBackground { datasource.canRemove(candidate) } }
        let supplied = try XCTUnwrap(pair("電信"))
        XCTAssertFalse(canRemove(supplied))
        try add("電信") // Now it is a pair of the user too, as after a pick.
        let used = try XCTUnwrap(pair("電信"))
        XCTAssertTrue(used.isOfUser)
        XCTAssertFalse(canRemove(used), "a supplied pair")
        XCTAssertFalse(inBackground { datasource.removeLearned(used) })
        try add("龘龘")
        let own = try XCTUnwrap(pair("龘龘"))
        XCTAssertTrue(canRemove(own))
        XCTAssertTrue(inBackground { datasource.removeLearned(own) })
        XCTAssertNil(pair("龘龘"))
        try add("龘龘")
        XCTAssertNotNil(pair("龘龘"))
    }

    private func words(_ word: String, after before: String, all: Bool = false) -> [Mapping] {
        let search = search!
        return inBackground { search.getRelatedByWord(word, after: before, getAllRecords: all) }
    }

    /// The first words after a commit
    private func start(_ word: String, _ count: Int) -> String { text(Array(words(word, after: word).prefix(count))) }

    private func text(_ list: [Mapping]) -> String { list.isEmpty ? "-" : list.map(\.word).joined(separator: " ") }

    private func pair(_ first: String, _ second: String) -> LimeIME.Related {
        LimeIME.Related(id: 0, parentWord: first, childWord: second, score: 0, baseScore: 0)
    }

    /// As the page of the related words
    private func delete(_ first: String, _ second: String) throws {
        XCTAssertGreaterThan(try datasource.performEditorMutation(.deleteRelated(id: 0, old: pair(first, second))).affectedRows, 0)
    }

    private func column(_ file: URL, _ query: String) throws -> String {
        var values: [String] = []
        try change(file) { values = try String.fetchAll($0, sql: query) }
        return values.joined(separator: " ")
    }

    private func cases(_ kind: String) throws -> [[String]] {
        let file = try String(contentsOf: repository.appendingPathComponent("scripts/next_word_cases.txt"), encoding: .utf8)
        let cases = file.components(separatedBy: "\n").map { $0.components(separatedBy: "\t") }.filter { $0[0] == kind }
        XCTAssertFalse(cases.isEmpty, kind)
        return cases
    }

    private func change(_ file: URL, _ work: (Database) throws -> Void) throws {
        let queue = try DatabaseQueue(path: file.path)
        try queue.write(work)
        try queue.close()
    }
}
