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
import ZIPFoundation
@testable import LimeIME

/// LIME 7 with the real language model, as the user gets it. It runs only in a build with `LIME7_MODEL` (LIME7.md). LdModelTest.java is the same for Android. The files for some tests are in the folder `TEST_RUNNER_LIME7_PRIVATE` of this
/// Mac and never in the repository. Without them, their tests are skipped.
final class LdModelTest: XCTestCase {
    private typealias DBServer = LimeIME.DBServer
    private typealias LimeDB = LimeIME.LimeDB
    private typealias Mapping = LimeIME.Mapping
    private typealias SearchServer = LimeIME.SearchServer
    private typealias SuppliedDatabase = LimeIME.SuppliedDatabase

    /// scripts/ldqp_examples.json. The fields are explained in docs/LDQP_EXAMPLES.md.
    private struct Example: Decodable {
        struct Table: Decodable { let file: String?, rows: [Entry]? }
        struct Step: Decodable {
            let keys: String?, each: [String]?, erase: Int?
            let first: [String]?, contains: [String]?, absent: [String]?
            let within: [String: Int]?, after: [String: [String]]?, taken: [String: Int]?
            let same: String?, differs: String?, character: Int?, top: Int?
        }
        struct Core: Decodable { let steps: [Step] }
        struct Entry: Decodable {
            let code: String, word: String, score: Int, base: Int
            init(from decoder: Decoder) throws {
                var list = try decoder.unkeyedContainer()
                code = try list.decode(String.self)
                word = try list.decode(String.self)
                score = try list.decode(Int.self)
                base = try list.decode(Int.self)
            }
        }
        struct Document: Decodable { let data: [String: Table]; let cases: [Example] }
        let id: String, data: String, smart: Bool, rows: [Entry]?, steps: [Step], core: Core?, tests: [String]
    }

    private let repository = RepositoryFiles.root
    private var root: URL!
    private var folder: URL!
    private var server: DBServer!
    private var datasource: LimeDB!
    private var wrong: [String] = []

    override func setUpWithError() throws {
        waitForFirstStarts()
        try XCTSkipUnless(SuppliedDatabase.hasModel, "only for a build with the language model")
        root = FileManager.default.temporaryDirectory.appendingPathComponent("ld-model-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        wrong = []
    }

    override func tearDownWithError() throws {
        waitForFirstStarts()
        datasource = nil
        server = nil
        if let root { try FileManager.default.removeItem(at: root) }
    }

    /// The examples of scripts/ldqp_examples.json. A case with the field `core` has another result there.
    func testTheExamplesWithTheRealModel() throws {
        let document = try JSONDecoder().decode(Example.Document.self, from: Data(contentsOf: repository.appendingPathComponent("scripts/ldqp_examples.json")))
        var count = 0
        for name in ["complete", "standard", "small"] {
            let table = try XCTUnwrap(document.data[name])
            var isClean = false
            for example in document.cases where example.data == name && example.tests.contains(where: { $0.hasPrefix("LdModelTest/") }) {
                if !isClean || example.rows != nil { try install(table, example.rows ?? []) }
                isClean = example.rows == nil
                runSteps(example)
                count += 1
            }
        }
        for one in wrong { NSLog("LdModelTest: %@", one) }
        XCTAssertGreaterThan(count, 40)
        XCTAssertTrue(wrong.isEmpty, "\(wrong.count): \(wrong)")
    }

    /// As in LIME 6: of several tones in a row the last one counts, and a pick takes them all.
    func testTheLastToneCounts() throws {
        try install(unzip("Database/phoneticcomplete.zip"), [])
        let search = phonetic(true)
        for (twice, once) in [("cl63", "cl3"), ("cl33", "cl3"), ("cl36", "cl6"), ("2k37", "2k7"), ("su3cl63", "su3cl3")] {
            let first = try XCTUnwrap(type(search, twice).first)
            XCTAssertEqual(first.word, type(search, once).first?.word, twice)
            XCTAssertEqual(search.getRealCodeLength(mapping: first, composing: twice), twice.count, twice)
        }
        XCTAssertEqual(wrong, [])
    }

    /// The two characters of each code have the same score, and the less common one is the first row. A single character stays in the order of the table,
    /// as in LIME 6 and DIME. In a phrase, the model decides.
    func testTheModelDecidesBetweenEqualRowsOfAPhrase() throws {
        try install(privateFile("phonetic.db"), [])
        for build in [true, false] {
            let search = phonetic(build)
            for (keys, word) in [("g4", "市"), ("w8", "它"), ("yji4", "做"), ("fu4", "企"), ("ap6", "門"),
                                 ("ej/ yji4", "工作"), ("wu0 fu4", "天氣"), ("204g4", "但是"), ("ru.4g4", "就是"), ("ji3ap6", "我們"), ("w8 ap6", "他們"),
                                 ("ej/yji", "工作"), ("wu0fu", "天氣"), ("20g", "但是"), ("ru.g", "就是"), ("jiap", "我們"), ("w8ap", "他們")] {
                let words = type(search, keys).map(\.word)
                NSLog("LdModelTest: %@ %d: %@", keys, build ? 1 : 0, words.prefix(8).joined(separator: " "))
                if words.first != word { wrong.append("\(keys) gives \(words.first ?? "nothing"), expected \(word)") }
            }
        }
        XCTAssertTrue(wrong.isEmpty, "\(wrong.count): \(wrong)")
    }

    /// Each input method without tones gives the rows of LIME 6 in the order of LIME 6 (scripts/input_method_cases.txt). The row of the
    /// full code is first. The phrases of lime-core can be between them.
    func testEachInputMethodKeepsTheOrderOfLime6() throws {
        let cases = try String(contentsOf: repository.appendingPathComponent("scripts/input_method_cases.txt"), encoding: .utf8)
            .split(separator: "\n").filter { !$0.hasPrefix("#") }.map { $0.split(separator: "\t").map(String.init) }
        try makeServer(shipped) { _ in }
        let files = Dictionary(cases.map { ($0[1], $0[0]) }) { first, _ in first }
        XCTAssertEqual(files.count, 12)
        for (table, file) in files { server.importZippedDb(sourceDbFile: repository.appendingPathComponent("Database/" + file), tableName: table) }
        XCTAssertTrue(try server.runFirstStart())
        let search = SearchServer(db: datasource)
        for one in cases {
            search.setTableName(one[1])
            let expected = Array(one[3...]), words = list(search, one[2]).dropFirst().map(\.word)
            let isCode = datasource.countRecords(one[1], "code = ?", [one[2]]) > 0
            if words.filter(expected.contains) != expected || isCode && words.first != expected[0] {
                wrong.append("\(one[1]) \(one[2]): \(words.prefix(12)), LIME 6: \(expected)")
            }
        }
        for one in wrong { NSLog("LdModelTest: %@", one) }
        XCTAssertTrue(wrong.isEmpty, "\(wrong.count): \(wrong)")
    }

    /// 你好 with the keys of each 注音 keyboard, with its tones and without them.
    func testEachPhoneticKeyboardFindsThePhrase() throws {
        try install(unzip("Database/phonetic.zip"), [])
        for (type, toned, plain) in [("standard", "su3cl3", "sucl"), ("et_41", "ne3hz3", "nehz"), ("hsu", "nefhwf", "nehw"), ("eten26", "nejhzj", "nehz")] {
            datasource.phoneticKeyboardType = type
            let search = phonetic(true)
            for (keys, code) in [(toned, "su3cl3"), (plain, "sucl")] {
                let first = try XCTUnwrap(self.type(search, keys).first)
                XCTAssertEqual(first.word, "你好", "\(type) \(keys)")
                XCTAssertEqual(first.code, code, "\(type) \(keys)")
                XCTAssertEqual(search.getRealCodeLength(mapping: first, composing: keys), keys.count, "\(type) \(keys)")
            }
        }
        XCTAssertEqual(wrong, [])
    }

    /// A word of three characters is in the list, and 項鍊 follows 金, so 金 and one pick give it too.
    func testAWordOfThreeCharacters() throws {
        try install(unzip("Database/phonetic.zip"), [])
        for keys in ["rup vu;4xu04", "rupvu;4xu04", "rupvu;xu0"] {
            XCTAssertTrue(type(phonetic(true), keys).contains { $0.word == "金項鍊" }, "\(keys): \(type(phonetic(true), keys).prefix(12).map(\.word))")
        }
        let search = phonetic(true)
        var next: [Mapping] = []
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInteractive).async {
            next = search.getRelatedByWord("金", after: "金", getAllRecords: true)
            done.signal()
        }
        done.wait()
        XCTAssertTrue(next.contains { $0.word == "項鍊" }, "\(next.prefix(20).map(\.word))")
        XCTAssertEqual(wrong, [])
    }

    /// ， and 。 for their own keys, as in LIME 6.
    func testACommaGivesTheFullWidthOne() throws {
        try install(unzip("Database/phonetic.zip"), [])
        let search = SearchServer(db: datasource)
        search.setTableName("custom")
        for (key, word) in [(",", "，"), (".", "。")] {
            let found = list(search, key)
            XCTAssertEqual(found.map(\.word), [key, word])
            XCTAssertFalse(found[0].isDefaultChoice, "Space writes \(word)")
        }
        XCTAssertTrue(list(phonetic(true), ",").contains { $0.word == "，" })
    }

    private func list(_ search: SearchServer, _ keys: String) -> [Mapping] {
        var list: [Mapping] = []
        let done = DispatchSemaphore(value: 0)
        // `sync` would stay on the main thread.
        DispatchQueue.global(qos: .userInteractive).async {
            list = search.getMappingByCode(keys)
            done.signal()
        }
        done.wait()
        return list
    }

    /// The rule of LIME 6 for 工做. The words can be others here, but not the rule.
    func testTheListDoesNotDependOnEarlierKeys() throws {
        try install(unzip("Database/phonetic.zip"), [])
        let search = phonetic(true)
        for (start, end) in [("ej/ ", "yji4"), ("ej/ ", "rm4"), ("u ", "m04"), ("g/ ", "up "), ("g4", "ru04"), ("g4", "g6")] {
            let keys = start + end, typed = type(search, keys).map(\.word)
            NSLog("LdModelTest: %@: %@", keys, typed.prefix(8).joined(separator: " "))
            for searches in [[start, keys], [keys]] {
                search.initialCache()
                var list: [Mapping] = []
                let done = DispatchSemaphore(value: 0)
                DispatchQueue.global(qos: .userInteractive).async {
                    for one in searches { list = search.getMappingByCode(one) }
                    done.signal()
                }
                done.wait()
                XCTAssertEqual(list.dropFirst().map(\.word), typed, "\(keys) with \(searches.count) searches")
            }
        }
        XCTAssertEqual(wrong, [])
    }

    /// Nothing that the user taught LIME 6 is gone after the first start, and the tables are still complete for LIME 6.
    func testARealDatabaseOfLime6KeepsAllLearning() throws {
        let user = try privateFile("user-6138.db"), dictionary = try unzip("Database/phoneticcomplete.zip")
        var before: Set<String> = []
        try makeServer(user) { db in
            try self.fillPhonetic(db, dictionary)
            try db.execute(sql: "UPDATE phonetic SET score=1+_id%7 WHERE _id%500=0; UPDATE related SET score=1+_id%5 WHERE _id%900=0 AND cword<>''")
            before = try self.learned(db)
        }
        XCTAssertGreaterThan(before.count, 200)
        let start = Date()
        XCTAssertTrue(try server.runFirstStart())
        NSLog("LdModelTest: the first start took %.1f s", Date().timeIntervalSince(start))
        XCTAssertFalse(try datasource.needsFirstStart())
        datasource = nil
        server = nil

        try open(folder.appendingPathComponent("lime.db")) { db in
            XCTAssertEqual(try Int.fetchOne(db, sql: "PRAGMA user_version"), 105)
            XCTAssertEqual(before.subtracting(try self.learned(db)), [], "not in the tables")
            XCTAssertLessThan(try Int.fetchOne(db, sql: "SELECT count(*) FROM related") ?? 0, 1000, "only the pairs of the user")
            let missing = try String.fetchAll(db, sql: """
                SELECT word FROM phonetic WHERE score>0 AND length(word) BETWEEN 2 AND 4
                    AND NOT EXISTS(SELECT 1 FROM ngram n WHERE n.context='' AND n.word=phonetic.word AND n.userscore>=phonetic.score)
                UNION ALL SELECT pword||cword FROM related WHERE score>0 AND cword<>''
                    AND NOT EXISTS(SELECT 1 FROM ngram n WHERE n.context=pword AND n.word=cword AND n.userscore>=related.score)
                """)
            XCTAssertEqual(missing, [], "not in ngram")
        }
    }

    // MARK: Helpers

    /// One list of lime-core is the short and the full one, so all fields of a step apply.
    private func runSteps(_ example: Example) {
        let search = phonetic(example.smart), steps = example.core?.steps ?? example.steps
        var others: [String: [String]] = [:]
        for step in steps {
            for input in [step.same, step.differs].compactMap({ $0 }) { others[input] = type(search, input).map(\.word) }
        }
        func check(_ step: Example.Step, _ input: String, _ rows: [Mapping]) {
            let words = rows.map(\.word), at = "\(example.id) \"\(input)\""
            func expect(_ isRight: Bool, _ what: @autoclosure () -> String) { if !isRight { wrong.append("\(at): \(what())") } }
            if let first = step.first { expect(Array(words.prefix(first.count)) == first, "\(words.prefix(first.count)), expected \(first)") }
            for word in step.absent ?? [] { expect(!words.contains(word), "\(word) is in the list") }
            if let same = step.same { expect(words.prefix(step.top ?? .max) == others[same]?.prefix(step.top ?? .max), "other list than \(same)") }
            if let other = step.differs { expect(words != others[other], "same list as \(other)") }
            for (limit, late) in step.after ?? [:] {
                let place = words.firstIndex(of: limit)
                expect(place != nil, "no \(limit)")
                for word in late { if let place, let found = words.firstIndex(of: word) { expect(found > place, "\(word) is before \(limit)") } }
            }
            for (word, last) in step.within ?? [:] {
                expect((words.firstIndex(of: word) ?? .max) < last, "\(word) at \(words.firstIndex(of: word).map { $0 + 1 } ?? 0)")
            }
            if let last = step.character { expect((words.firstIndex { $0.count == 1 } ?? words.count) < last, "no character in the first \(last)") }
            for word in step.contains ?? [] { expect(words.contains(word), "no \(word)") }
            for (word, keys) in step.taken ?? [:] {
                let taken = rows.first { $0.word == word }.map { search.getRealCodeLength(mapping: $0, composing: input) }
                expect(taken == keys, "\(word) takes \(taken ?? -1), expected \(keys)")
            }
        }
        var typed = ""
        for step in steps {
            if let inputs = step.each {
                for input in inputs { check(step, input, type(search, input)) }
                typed = ""
                continue
            }
            var before = typed
            if let keys = step.keys { typed += keys }
            if let count = step.erase {
                typed = String(typed.dropLast(count))
                before = String(typed.dropLast())
            }
            check(step, typed, type(search, typed, after: before))
        }
    }

    /// As the keyboard does, and each list must be from lime-core.
    private func type(_ search: SearchServer, _ input: String, after typed: String = "") -> [Mapping] {
        if typed.isEmpty { search.initialCache() }
        var list: [Mapping] = []
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInteractive).async {
            for end in (typed.count + 1)...input.count { list = search.getMappingByCode(String(input.prefix(end))) }
            done.signal()
        }
        done.wait()
        if !list.contains(where: { $0.found != nil }) { wrong.append("the present search answers \(input)") }
        return Array(list.dropFirst())
    }

    private func phonetic(_ build: Bool) -> SearchServer {
        let search = SearchServer(db: datasource)
        search.setTableName("phonetic")
        search.smartChineseInput = build
        return search
    }

    private func install(_ table: Example.Table, _ changed: [Example.Entry]) throws {
        if let file = table.file { return try install(try unzip(file), changed) }
        try makeServer(shipped) { db in
            for row in table.rows ?? [] {
                let plain = String(row.code.prefix(1)) + row.code.dropFirst().filter { !"3467 ".contains($0) }
                try db.execute(sql: "INSERT INTO phonetic(code,code3r,word,score,basescore) VALUES(?,?,?,?,?)",
                               arguments: [row.code, plain, row.word, row.score, row.base])
            }
        }
        XCTAssertTrue(try server.runFirstStart())
    }

    private func install(_ table: URL, _ changed: [Example.Entry]) throws {
        try makeServer(shipped) { db in
            try self.fillPhonetic(db, table)
            for row in changed {
                try db.execute(sql: "UPDATE phonetic SET score=?,basescore=? WHERE code=? AND word=?", arguments: [row.score, row.base, row.code, row.word])
            }
        }
        XCTAssertTrue(try server.runFirstStart())
    }

    private var shipped: URL { repository.appendingPathComponent("Database/lime.db") }

    /// Each database has its own folder.
    private func makeServer(_ content: URL, _ change: (Database) throws -> Void) throws {
        datasource = nil
        server = nil
        folder = root.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let lime = folder.appendingPathComponent("lime.db")
        try FileManager.default.copyItem(at: content, to: lime)
        try open(lime, change)
        server = DBServer(_testDatabaseDirectory: folder)
        datasource = try XCTUnwrap(server._datasourceForTesting)
        datasource.setTableName("phonetic")
    }

    private func fillPhonetic(_ db: Database, _ table: URL) throws {
        try db.execute(sql: "ATTACH DATABASE ? AS source", arguments: [table.path])
        try db.execute(sql: """
            DELETE FROM main.phonetic;
            INSERT INTO main.phonetic(code,code3r,word,score,basescore)
                SELECT code,code3r,word,coalesce(score,0),coalesce(basescore,0) FROM source.phonetic ORDER BY _id;
            DETACH DATABASE source;
            """)
    }

    private func learned(_ db: Database) throws -> Set<String> {
        var rows = try Set(String.fetchAll(db, sql: "SELECT pword||'|'||cword||'|'||score FROM related WHERE score>0 AND cword<>''"))
        for table in try String.fetchAll(db, sql: """
            SELECT name FROM sqlite_master WHERE type='table' AND name NOT IN('related','dictionary') AND sql LIKE '%code3r%' AND sql LIKE '%score%'
            """) {
            rows.formUnion(try String.fetchAll(db, sql: "SELECT '\(table)|'||ifnull(code,'')||'|'||ifnull(word,'')||'|'||score FROM [\(table)] WHERE score>0"))
        }
        return rows
    }

    private func unzip(_ path: String) throws -> URL {
        let folder = root.appendingPathComponent("zip-\(UUID().uuidString)")
        try FileManager.default.unzipItem(at: repository.appendingPathComponent(path), to: folder)
        return try XCTUnwrap(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first { $0.pathExtension == "db" })
    }

    private func privateFile(_ name: String) throws -> URL {
        let folder = try XCTUnwrap(ProcessInfo.processInfo.environment["LIME7_PRIVATE"].map(URL.init(fileURLWithPath:)) ?? root)
        let file = folder.appendingPathComponent(name)
        try XCTSkipUnless(FileManager.default.isReadableFile(atPath: file.path), "no file \(name)")
        return file
    }

    /// Without a transaction, because SQLite permits no ATTACH in one.
    private func open(_ file: URL, _ work: (Database) throws -> Void) throws {
        let queue = try DatabaseQueue(path: file.path)
        try queue.writeWithoutTransaction(work)
        try queue.close()
    }
}
