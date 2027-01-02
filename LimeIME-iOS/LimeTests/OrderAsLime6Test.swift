import GRDB
import LimeCoreC
import XCTest
@testable import LimeIME

/// The lists of the input tables have the same order as in LIME 6 after the same picks. LIME 6 itself gave the order in order_as_lime6.json, and its part
/// "about" explains the steps. OrderAsLime6Test.java reads the same file for Android.
final class OrderAsLime6Test: XCTestCase {
    // The test target compiles Shared as well. Without these names the tests would mix two copies.
    private typealias DBServer = LimeIME.DBServer
    private typealias LimeDB = LimeIME.LimeDB
    private typealias LimeLd = LimeIME.LimeLd
    private typealias Mapping = LimeIME.Mapping
    private typealias SearchServer = LimeIME.SearchServer
    private typealias SuppliedDatabase = LimeIME.SuppliedDatabase

    private struct Data: Decodable {
        struct Row: Decodable {
            let code: String, word: String, score: Int, base: Int?
            init(from decoder: Decoder) throws {
                var row = try decoder.unkeyedContainer()
                (code, word, score) = (try row.decode(String.self), try row.decode(String.self), try row.decode(Int.self))
                base = try row.decodeNil() ? nil : row.decode(Int.self)
            }
        }
        struct Step: Decodable {
            let `do`: String
            let keys: String?, code: String?, word: String?, times: Int?, name: String?, on: Bool?, what: String?, parts: [[String]]?
        }
        struct Case: Decodable {
            let name: String, table: String, steps: [Step], iphone: [[String]]
        }
        let rows: [String: [Row]], cases: [Case]
    }

    private let root = RepositoryFiles.root
    private var folder: URL!
    private var oldSupplied: URL?
    private var datasource: LimeDB!
    private var server: SearchServer!
    private var table = ""
    private var lime: URL { folder.appendingPathComponent("lime.db") }

    override func setUp() {
        waitForFirstStarts()
        oldSupplied = SuppliedDatabase.url
    }
    override func tearDown() {
        waitForFirstStarts()
        SuppliedDatabase.url = oldSupplied
    }

    func testEachListHasTheOrderOfLime6() throws {
        let file = root.appendingPathComponent("LimeStudio/app/src/androidTest/resources/order_as_lime6.json")
        let data = try JSONDecoder().decode(Data.self, from: Foundation.Data(contentsOf: file))
        XCTAssertGreaterThanOrEqual(data.cases.count, 24)
        for one in data.cases {
            table = one.table
            try inNewFolder(try XCTUnwrap(data.rows[table])) {
                try run(one)
            }
        }
    }

    /// The scores of LIME 6 become counts at the first start.
    private func inNewFolder(_ rows: [Data.Row], _ work: () throws -> Void) throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("order-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            (server, datasource) = (nil, nil)
            try? FileManager.default.removeItem(at: folder)
        }
        try FileManager.default.copyItem(at: root.appendingPathComponent("Database/lime.db"), to: lime)
        let queue = try DatabaseQueue(path: lime.path)
        try queue.write { db in
            try db.execute(sql: "DELETE FROM \(table)")
            for row in rows {
                try db.execute(sql: "INSERT INTO \(table)(code,code3r,word,score,basescore) VALUES(?,?,?,?,?)",
                               arguments: [row.code, row.code.filter { !"3467 ".contains($0) }, row.word, row.score, row.base])
            }
        }
        try queue.close()
        let supplied = folder.appendingPathComponent("supplied.db")
        try makeSuppliedDatabase(supplied, words: [("", "乙", -1), ("", "己", -1), ("乙", "己", -1)]) // for the built phrase
        SuppliedDatabase.url = supplied
        let files = DBServer(_testDatabaseDirectory: folder)
        datasource = try XCTUnwrap(files._datasourceForTesting)
        XCTAssertTrue(try files.runFirstStart())
        datasource.setTableName(table)
        server = SearchServer(db: datasource)
        server.setTableName(table)
        server.applyPrefsToDatabase()
        try work()
    }

    private func run(_ one: Data.Case) throws {
        var lists = one.iphone.makeIterator(), built = Set<String>()
        for step in one.steps {
            switch step.do {
            case "pick":
                let keys = try XCTUnwrap(step.keys), code = try XCTUnwrap(step.code), word = try XCTUnwrap(step.word)
                for _ in 0..<(step.times ?? 1) {
                    let before = try count(code, word)
                    try take(find(keys, word))
                    XCTAssertEqual(try count(code, word), before + 1, "\(one.name): \(code) \(word)")
                }
            case "built":
                let parts = try XCTUnwrap(step.parts), phrase = try find(parts[parts.count - 1][0], parts[parts.count - 1][1])
                XCTAssertNotEqual((phrase.found?.sources ?? 0) & LimeLd.built, 0, one.name)
                built.insert(phrase.word)
                let before = try count(parts[0][0], parts[0][1])
                take(phrase)
                XCTAssertEqual(try count(parts[0][0], parts[0][1]), before + 1, one.name)
            case "switch":
                // iOS has no switch for the physical keyboard.
                guard step.name == "learning_switch" else { continue }
                server.sortSuggestions = step.on == true
                server.applyPrefsToDatabase()
            case "none": takeWithoutARow(step)
            case "list":
                let want = try XCTUnwrap(lists.next()).filter { !built.contains($0) }, keys = try XCTUnwrap(step.keys)
                XCTAssertEqual(try list(keys), want, "\(one.name), \(keys)")
            default: XCTFail("\(step)")
            }
        }
        XCTAssertNil(lists.next(), one.name)
    }

    /// The keyboard never searches on the main thread.
    private func search(_ keys: String) throws -> [Mapping] {
        let datasource = datasource!
        var result: [Mapping]?
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInteractive).async {
            result = datasource.searchLd(keys, build: true, turn: datasource.newLdSearch(keys))
            done.signal()
        }
        done.wait()
        return try XCTUnwrap(result, keys)
    }

    private func list(_ keys: String) throws -> [String] {
        try search(keys).filter {
            guard let found = $0.found, found.sources & Int(LIME_LD_TABLE) != 0 else { return false }
            // 注音 has only the rows for exactly these keys here. The order of the other results is the one of 連打.
            let isExact = found.keys == keys.count && found.flags & (LimeLd.unfinished | Int(LIME_LD_OTHER_TONE)) == 0
            return isExact || table != "phonetic"
        }.map(\.word)
    }

    private func find(_ keys: String, _ word: String) throws -> Mapping {
        try XCTUnwrap(search(keys).first { $0.word == word }, "\(keys) has no \(word)")
    }

    /// As the keyboard: one input with one pick
    private func take(_ picked: Mapping) {
        server.commit(picked, hasKeys: true) {}
        server.endLdInput()
        learn(picked)
    }

    private func learn(_ picked: Mapping) {
        server.learnRelatedPhraseAndUpdateScore(picked)
        let done = expectation(description: "the learning has ended")
        server.postFinishInput { done.fulfill() }
        wait(for: [done], timeout: 120)
    }

    private func takeWithoutARow(_ step: Data.Step) {
        let types = ["related": Mapping.RecordType.relatedPhrase, "typed": Mapping.RecordType.composingCode, "emoji": Mapping.RecordType.emoji]
        // The keyboard does not call the learning if keys stay.
        guard let type = types[step.what ?? ""] else { return }
        learn(Mapping(id: 0, code: step.keys ?? "", word: step.word ?? "", score: 0, baseScore: 0, recordType: type, pword: type == Mapping.RecordType.relatedPhrase ? "甲" : nil))
    }

    private func count(_ code: String, _ word: String) throws -> Int {
        let queue = try DatabaseQueue(path: lime.path)
        defer { try? queue.close() }
        return try queue.read {
            try Int.fetchOne($0, sql: "SELECT userscore FROM ngram WHERE context=? AND word=?", arguments: ["@#\(table)/\(code)", word]) ?? 0
        }
    }
}
