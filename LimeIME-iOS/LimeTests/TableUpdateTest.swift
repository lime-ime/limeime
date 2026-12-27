import CryptoKit
import Darwin
import GRDB
import XCTest
import ZIPFoundation
@testable import LimeIME

/// The common tables of DIME and LIME for 注音, 倉頡 and 行列, and the update of an installed older table. The files are in Database/, so no test needs the network.
final class TableUpdateTest: XCTestCase {
    // The test target compiles Shared as well. Without these names the tests would mix two copies.
    private typealias DBServer = LimeIME.DBServer
    private typealias LimeDB = LimeIME.LimeDB
    private typealias Mapping = LimeIME.Mapping
    private typealias SuppliedDatabase = LimeIME.SuppliedDatabase

    private let database = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Database")
    private let sizes = ["cj": 119_087, "phonetic": 97_925, "array": 32_851]
    private var folder: URL!
    private var oldSupplied: URL?
    private var server: DBServer!
    private var datasource: LimeDB!
    private var verifyOlderFixture = false
    private var lime: URL { folder.appendingPathComponent("lime.db") }

    override func setUpWithError() throws {
        oldSupplied = SuppliedDatabase.url
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("table-update-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: database.appendingPathComponent("lime.db"), to: lime)
        let supplied = folder.appendingPathComponent("supplied.db")
        try makeSuppliedDatabase(supplied)
        SuppliedDatabase.url = supplied
        server = DBServer(_testDatabaseDirectory: folder)
        datasource = try XCTUnwrap(server._datasourceForTesting)
    }

    override func tearDownWithError() throws {
        guard verifyOlderFixture else {
            SuppliedDatabase.url = oldSupplied
            (datasource, server) = (nil, nil)
            try FileManager.default.removeItem(at: folder)
            return
        }
        defer {
            SuppliedDatabase.url = oldSupplied
            (datasource, server) = (nil, nil)
        }
        XCTAssertFalse(try datasource.needsFirstStart())
        let before = try olderFixtureContents()
        try datasource.closeForReplacement()
        try assertNoOlderFixtureDescriptors()
        XCTAssertEqual(try olderFixtureContents(), before)
        try assertNoOlderFixtureDescriptors()
        try FileManager.default.removeItem(at: folder)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        print("Older-table fixture \(folder.lastPathComponent) verified and removed")
    }

    func testTheListHasOneTableForEachOfTheThree() throws {
        for (table, rows) in sizes {
            let family = try XCTUnwrap(LimeIME.IMCatalog.families.first { $0.id == table })
            XCTAssertEqual(family.variants.map(\.filename), ["lime7/\(table).limedb"])
            let variant = family.variants[0], file = database.appendingPathComponent(variant.filename)
            XCTAssertEqual(variant.recordCount, rows)
            XCTAssertEqual(variant.compressedKB, Int((Double(try Data(contentsOf: file).count) / 1024).rounded()))
            XCTAssertTrue(variant.downloadURL.absoluteString.hasSuffix("/Database/lime7/\(table).limedb"))
            try install(variant.filename, table)
            XCTAssertEqual(server.getImConfig(table, "version"), variant.version)
            XCTAssertFalse(isOlder(table), "the present table")
        }
        let others = LimeIME.IMCatalog.families.filter { sizes[$0.id] == nil }
        XCTAssertEqual(others.map(\.id), ["cj4", "cj5", "scj", "ecj", "dayi", "tricode", "ez", "array10", "wb", "hs", "pinyin", "custom"])
        XCTAssertEqual(others.flatMap(\.variants).filter { $0.version != nil || $0.filename.contains("/") }.map(\.id), [])
    }

    func testWhichTableIsOlder() throws {
        verifyOlderFixture = true
        for (file, table) in [("cj.zip", "cj"), ("cjbig5.zip", "cj"), ("cjhk.zip", "cj"), ("cj.limedb", "cj"), ("cjbig5.limedb", "cj"), ("cjhk.limedb", "cj"), ("array.zip", "array"),
                              ("array.limedb", "array"), ("phonetic.zip", "phonetic"), ("phonetic.limedb", "phonetic"), ("phoneticbig5.zip", "phonetic")] {
            try stageOlderFixture(file, table)
            XCTAssertTrue(isOlder(table), file)
            server.setImConfig(table, "version", "my own")
            XCTAssertTrue(isOlder(table), "\(file) with a version of the user")
            XCTAssertFalse(server.hasSuppliedPhrases(table), file)
        }
        try stageOlderFixture("phoneticcomplete.zip", "phonetic")
        XCTAssertTrue(server.hasSuppliedPhrases("phonetic"), "the notice about 連打")
        typealias Older = LimeIME.IMOlderTable
        for (table, version) in [("cj", "lime-core-cj-hkscs-8-41ff4f3dcd-model-36a4ebf5-lime"), ("array", "v2026-1.0-20260329"), ("array", "array30-regular-v2026-1.0"), ("array", "ar30reg-v2026-1.0")] {
            XCTAssertTrue(Older.isOlder(table, source: "", version: version), version)
        }
        XCTAssertTrue(Older.isOlder("array", source: "array30-OkidoKey-regular-v2023-1.0.cin", version: ""))
        for (table, source, version) in [("cj", "my.cin", ""), ("cj", "", ""), ("cj", "my.cin", "1.0"), ("cj5", "cj5", ""), ("dayi", "dayi", ""), ("phonetic", "cj", "")] {
            XCTAssertFalse(Older.isOlder(table, source: source, version: version), "\(table) \(source)")
        }
        let own = folder.appendingPathComponent("own.cin")
        try "%gen_inp\n%ename own\n%cname 我的倉頡\n%keyname begin\na 日\n%keyname end\n%chardef begin\na 日\n%chardef end\n".write(to: own, atomically: true, encoding: .utf8)
        let done = expectation(description: "the file is in the table")
        datasource.importTxtFileAsync(at: own.path, tableName: "cj") { error in
            XCTAssertNil(error)
            done.fulfill()
        }
        wait(for: [done], timeout: 30)
        XCTAssertFalse(isOlder("cj"), "a table of the user")

        // The fixture owns this migration and joins it before tearing down its files.
        XCTAssertTrue(try datasource.needsFirstStart())
        XCTAssertTrue(try server.runFirstStart())
        XCTAssertFalse(try datasource.needsFirstStart())
        try open { db in
            try db.execute(sql: "INSERT INTO ngram(context, word, userscore) VALUES ('@older-table-teardown-fixture', 'fixture', 7)")
        }
    }

    func testAnUpdateOfCangjieKeepsWhatTheUserHas() throws {
        try checkUpdate("cj", from: "cj.limedb", layout: "limenum")
        XCTAssertEqual(try rows("SELECT count(*) FROM cj WHERE basescore=-1"), ["1143"])
    }

    func testAnUpdateOfPhoneticKeepsWhatTheUserHas() throws { try checkUpdate("phonetic", from: "phoneticcomplete.zip", layout: "phoneticet41") }

    /// The numbers of the user: a word that is not first, one that the new table does not have, the layout, the end key, the name, and the switch
    private func checkUpdate(_ table: String, from old: String, layout: String) throws {
        try install(old, table)
        try firstStart()
        let code = try XCTUnwrap(rows("""
            SELECT t.code FROM \(table) AS t WHERE length(word)=1 GROUP BY code HAVING count(*) BETWEEN 3 AND 9 ORDER BY code LIMIT 1 OFFSET 50
            """).first)
        let before = list(table, code), word = before[2]
        let gone = try XCTUnwrap(rows("SELECT code||' '||word FROM \(table) ORDER BY _id DESC").first { try !isSupplied(table, $0) }).split(separator: " ").map(String.init)
        for _ in 1...3 { pick(table, code, word) }
        pick(table, gone[0], gone[1])
        XCTAssertEqual(list(table, code).first, word)
        try open { db in
            try db.execute(sql: "DELETE FROM im WHERE code='\(table)' AND title IN ('keyboard','limeendkey','name','disable')")
            try db.execute(sql: """
                INSERT INTO im(code,title,desc,keyboard) VALUES('\(table)','keyboard','我的鍵盤','\(layout)');
                INSERT INTO im(code,title,desc) VALUES('\(table)','limeendkey',';'),('\(table)','name','我的名稱'),('\(table)','disable','true');
                """)
        }
        let learned = try counts(table)
        XCTAssertEqual(learned, ["\(code) \(word) 3", "\(gone[0]) \(gone[1]) 1"].sorted())
        let info = "SELECT title||'|'||coalesce(desc,'')||'|'||coalesce(keyboard,'') FROM im WHERE code='\(table)' AND title IN ('keyboard','limeendkey','name','disable') ORDER BY title"
        let settings = try rows(info), all = try rows("SELECT code||' '||word FROM \(table) ORDER BY _id")

        // A damaged download changes nothing.
        let bad = folder.appendingPathComponent("bad.limedb")
        try Data(contentsOf: database.appendingPathComponent("lime7/\(table).limedb")).prefix(300_000).write(to: bad)
        XCTAssertThrowsError(try importDatabaseFile(server: server, url: bad, tableName: table, restoreLearning: true))
        XCTAssertEqual(try rows("SELECT code||' '||word FROM \(table) ORDER BY _id"), all)
        XCTAssertEqual(try rows(info), settings)
        XCTAssertEqual(try counts(table), learned)
        XCTAssertTrue(isOlder(table))

        for round in 1...2 { // The second time it is the same table again.
            try install("lime7/\(table).limedb", table)
            try firstStart()
            XCTAssertEqual(try rows("SELECT count(*) FROM \(table)"), ["\(sizes[table]! + 1)"], "round \(round)")
            XCTAssertEqual(try rows("SELECT code||' '||word FROM \(table) ORDER BY _id DESC LIMIT 1"), [gone.joined(separator: " ")])
            XCTAssertEqual(list(table, code).first, word, "round \(round)")
            XCTAssertEqual(try counts(table), learned, "nothing counts two times, round \(round)")
            XCTAssertEqual(try rows(info), settings, "round \(round)")
            XCTAssertEqual(server.getImConfig(table, "version"), LimeIME.IMCatalog.common(table)?.version)
            XCTAssertFalse(isOlder(table))
            XCTAssertEqual(try rows("SELECT name FROM sqlite_master WHERE name='old_rows'"), [], "the list never goes into lime.db")
        }
        XCTAssertEqual(try difference(table, "SELECT code,word FROM \(table)"), [gone.joined(separator: " ")])
    }

    /// The tap on 更新, with the download from a local file. The switch 還原已學習記錄 is off, and it has no effect here and does not change.
    @MainActor
    func testTheTapKeepsThePicksAlsoWithTheSwitchOff() async throws {
        let old = LimeIME.IMVariant.baseURL, preferences = LimeIME.LIMEPreferenceManager.shared, wasOn = preferences.restoreOnImport(for: "cj")
        defer {
            LimeIME.IMVariant.baseURL = old
            preferences.setRestoreOnImport(wasOn, for: "cj")
        }
        try install("cj.limedb", "cj")
        try firstStart()
        let word = list("cj", "a")[1]
        for _ in 1...2 { pick("cj", "a", word) }
        preferences.setRestoreOnImport(false, for: "cj")
        let manager = LimeIME.IMDownloadManager(server: server), variant = try XCTUnwrap(LimeIME.IMCatalog.common("cj"))
        func wait(_ what: String, _ isDone: () -> Bool) async throws {
            let end = Date().addingTimeInterval(60)
            while !isDone(), Date() < end { try await Task.sleep(nanoseconds: 50_000_000) }
            XCTAssertTrue(isDone(), "\(what): \(manager.state(for: variant))")
        }
        try await wait("older") { manager.olderTables == ["cj"] }

        let bad = folder.appendingPathComponent("bad/lime7")
        try FileManager.default.createDirectory(at: bad, withIntermediateDirectories: true)
        try Data(contentsOf: database.appendingPathComponent("lime7/cj.limedb")).prefix(300_000).write(to: bad.appendingPathComponent("cj.limedb"))
        LimeIME.IMVariant.baseURL = bad.deletingLastPathComponent().absoluteString
        manager.update("cj")
        try await wait("damaged") { if case .error = manager.state(for: variant) { return true } else { return false } }
        XCTAssertEqual(manager.olderTables, ["cj"], "the offer stays")
        XCTAssertEqual(try rows("SELECT count(*) FROM cj"), ["37244"])

        LimeIME.IMVariant.baseURL = database.absoluteString
        manager.update("cj")
        try await wait("installed") { manager.state(for: variant) == .installed }
        XCTAssertEqual(manager.olderTables, [])
        XCTAssertFalse(preferences.restoreOnImport(for: "cj"), "the switch of the user")
        try firstStart()
        XCTAssertEqual(try rows("SELECT count(*) FROM cj"), ["119087"])
        XCTAssertEqual(try counts("cj"), ["a \(word) 2"])
        XCTAssertEqual(list("cj", "a").first, word)
    }

    /// Also without a pick. The user edited one supplied row, so the supplied one comes back beside it.
    func testARowThatTheUserAddedStays() throws {
        for (table, file) in [("cj", "cj.zip"), ("phonetic", "phoneticcomplete.zip"), ("array", "array.zip")] {
            try install(file, table)
            try firstStart()
            _ = try server.performEditorMutation(.addMapping(table: table, code: "zzx", word: "我加的"))
            let row = try XCTUnwrap(datasource.getRecordList(table, nil, searchByCode: false, 1, 200).first)
            _ = try server.performEditorMutation(.updateMapping(table: table, id: row.id, old: row, code: row.code, word: "我改的"))
            try install("lime7/\(table).limedb", table)
            try firstStart()
            XCTAssertEqual(try difference(table, "SELECT code,word FROM \(table)"), ["zzx 我加的", "\(row.code) 我改的"].sorted(), file)
            XCTAssertEqual(try rows("SELECT count(*) FROM \(table)"), ["\(sizes[table]! + 2)"], file)
        }
    }

    // MARK: Helpers

    /// Classification uses the same lifecycle mutation without scheduling app publication.
    /// Separate download and FirstStart tests exercise the app's publication path.
    private func stageOlderFixture(_ name: String, _ table: String) throws {
        let source = database.appendingPathComponent(name)
        let staging = folder.appendingPathComponent("staged.db")
        let archive = try Archive(url: source, accessMode: .read)
        let member = try DBServer.singleImportDatabase(in: archive.filter { $0.type == .file }.map(\.path))
        try archive.extractChecked(try XCTUnwrap(archive[member]), to: staging)
        defer { try? FileManager.default.removeItem(at: staging) }
        try server.performTableLifecycleMutation(.replaceFromStaging(table: table,
                                                                     stagingDatabaseURL: staging,
                                                                     sourceTable: nil,
                                                                     preserveLearning: true,
                                                                     publishImmediately: false))
    }

    private func olderFixtureContents() throws -> SHA256.Digest {
        var config = Configuration()
        config.readonly = true
        let reader = try DatabaseQueue(path: lime.path, configuration: config)
        let digest = try reader.read { db in
            XCTAssertEqual(try String.fetchOne(db, sql: "PRAGMA quick_check"), "ok")
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT userscore FROM ngram WHERE context='@older-table-teardown-fixture' AND word='fixture'"), 7)
            XCTAssertEqual(try String.fetchAll(db, sql: "SELECT word FROM cj WHERE code='a' ORDER BY word"), ["日"])
            var hash = SHA256()
            for sql in ["SELECT * FROM cj ORDER BY _id", "SELECT * FROM array ORDER BY _id",
                        "SELECT * FROM phonetic ORDER BY _id", "SELECT * FROM ngram ORDER BY context, word"] {
                let cursor = try Row.fetchCursor(db, sql: sql)
                while let row = try cursor.next() {
                    hash.update(data: Data((row.description + "\n").utf8))
                }
            }
            return hash.finalize()
        }
        try reader.close()
        return digest
    }

    private func assertNoOlderFixtureDescriptors() throws {
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let descriptors = (0..<getdtablesize()).compactMap { fd -> String? in
            guard fcntl(fd, F_GETPATH, &path) == 0 else { return nil }
            let file = URL(fileURLWithPath: String(cString: path))
            guard file.deletingLastPathComponent().lastPathComponent == folder.lastPathComponent else { return nil }
            return "\(fd):\(file.lastPathComponent)"
        }
        print("Older-table fixture \(folder.lastPathComponent) open descriptors: \(descriptors)")
        guard descriptors.isEmpty else { throw OlderFixtureError.openDescriptors(descriptors) }
    }

    private enum OlderFixtureError: Error {
        case openDescriptors([String])
    }

    private func install(_ file: String, _ table: String) throws {
        try importDatabaseFile(server: server, url: database.appendingPathComponent(file), tableName: table, restoreLearning: true)
    }

    private func isOlder(_ table: String) -> Bool {
        LimeIME.IMOlderTable.isOlder(table, source: server.getImConfig(table, "source"), version: server.getImConfig(table, "version"))
    }

    /// An import runs it again, and the app may do it at the same time.
    private func firstStart() throws {
        let end = Date().addingTimeInterval(60)
        while try isNeeded(), try !server.runFirstStart(), Date() < end { Thread.sleep(forTimeInterval: 0.05) }
        XCTAssertFalse(try isNeeded())
    }

    private func isNeeded() throws -> Bool { try DatabaseQueue(path: lime.path).read(LimeIME.FirstStart.isNeeded) }

    private func pick(_ table: String, _ code: String, _ word: String) {
        XCTAssertNoThrow(try datasource.learnPick(Mapping(id: 0, code: code, word: word, score: 0, baseScore: 0), tableName: table, []))
    }

    /// The order of the rows of this code, as the keyboard shows them
    private func list(_ table: String, _ code: String) -> [String] {
        datasource.setTableName(table)
        let datasource = datasource!
        var found: [Mapping] = []
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInteractive).async {
            found = datasource.searchLd(code, build: true, turn: datasource.newLdSearch(code)) ?? []
            done.signal()
        }
        done.wait()
        return found.filter { $0.found?.keys == code.count && ($0.found?.sources ?? 0) & LimeIME.LimeLd.table != 0 }.map(\.word)
    }

    private func open(_ work: (Database) throws -> Void) throws {
        try DatabaseQueue(path: lime.path).write(work)
    }

    private func rows(_ sql: String) throws -> [String] {
        let queue = try DatabaseQueue(path: lime.path)
        return try queue.read { try Row.fetchAll($0, sql: sql).map { ($0[0] as DatabaseValue).storage.value.map { "\($0)" } ?? "" } }
    }

    private func counts(_ table: String) throws -> [String] {
        try rows("SELECT substr(context,\(table.count + 4))||' '||word||' '||userscore FROM ngram WHERE context GLOB '@#\(table)/*' AND userscore>0").sorted()
    }

    private lazy var supplied: [String: Set<String>] = [:]

    private func isSupplied(_ table: String, _ row: String) throws -> Bool {
        if supplied[table] == nil {
            let queue = try DatabaseQueue(path: unzipped(table).path)
            supplied[table] = try Set(queue.read { try String.fetchAll($0, sql: "SELECT code||' '||word FROM \(table)") })
        }
        return supplied[table]!.contains(row)
    }

    /// The .limedb is a ZIP file.
    private func unzipped(_ table: String) throws -> URL {
        let file = folder.appendingPathComponent("new-\(table).db")
        guard !FileManager.default.fileExists(atPath: file.path) else { return file }
        let archive = try Archive(url: database.appendingPathComponent("lime7/\(table).limedb"), accessMode: .read)
        _ = try archive.extract(try XCTUnwrap(archive.first { $0.type == .file }), to: file)
        return file
    }

    /// What of the result the new table does not have
    private func difference(_ table: String, _ sql: String) throws -> [String] {
        let all = try rows("SELECT code||' '||word FROM (\(sql))")
        return try all.filter { try !isSupplied(table, $0) }.sorted()
    }
}
