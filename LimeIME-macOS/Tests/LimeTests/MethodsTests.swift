import XCTest
import AppKit
@testable import LimeIME
@testable import LIME
@testable import LimeMacCore

/// Item 206, part 4: the tables of the 輸入法 page. The table branch is a folder of the test, made from the supplied lime.db.
final class MethodsTests: Fixture {
    private var seed: URL!
    private var files: URL!
    private var page: MethodsModel!
    private var savedMethod: Any?
    private var available: [InputMethod] = []
    private var off: Set<InputMethod> = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        MacSettingsHooks.install()
        model = nil
        seed = folder.appendingPathComponent("seed.db")
        try FileManager.default.copyItem(at: database, to: seed)
        files = folder.appendingPathComponent("tables")
        try FileManager.default.createDirectory(at: files.appendingPathComponent("lime7"), withIntermediateDirectories: true)
        MacTables.folder = files
        savedMethod = UserDefaults.standard.object(forKey: PreferenceKey.method)
        available = Preferences.availableMethods
        off = Preferences.offMethods
        page = MethodsModel()
        let live: URL = database, supplied: URL = seed
        page.database = { live }
        page.supplied = { supplied }
        // Without the input method: no session has a handle to close.
        page.change = { write, completion in
            do { try write(live); completion(nil) } catch { completion(error) }
        }
    }

    override func tearDownWithError() throws {
        MacTables.folder = nil
        UserDefaults.standard.set(savedMethod, forKey: PreferenceKey.method)
        Preferences.availableMethods = available
        Preferences.offMethods = off
        LimeInputController.database = nil
        LimeInputController.seed = nil
        try super.tearDownWithError()
    }

    private func wait(_ what: String, _ done: () -> Bool) {
        let limit = Date().addingTimeInterval(60)
        while !done(), Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(done(), what)
    }

    @discardableResult
    private func value(_ sql: String, in file: URL? = nil) throws -> String? {
        try Database.sql(file ?? database, [sql])
    }

    private func key(_ table: String, _ title: String, in file: URL? = nil) throws -> String? {
        try value("SELECT desc FROM im WHERE code='\(table)' AND title='\(title)'", in: file)
    }

    /// A file of the table branch: the supplied rows of `table` with one more row, and `im` as a file for the phones has it.
    @discardableResult
    private func tableFile(_ path: String, table: String, im: [String: String], oldRows: Bool = true,
                           rows: String = "SELECT code,code3r,word,related,score,basescore FROM seed.TABLE") throws -> URL {
        let file = files.appendingPathComponent(path)
        XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: nil))
        var sql = ["ATTACH '\(seed.path.replacingOccurrences(of: "'", with: "''"))' AS seed",
                   "CREATE TABLE \(table)(_id INTEGER PRIMARY KEY AUTOINCREMENT, code text, code3r text, word text, related text, score integer, basescore integer)",
                   "INSERT INTO \(table)(code,code3r,word,related,score,basescore) " + rows.replacingOccurrences(of: "TABLE", with: table),
                   "CREATE TABLE im(_id INTEGER PRIMARY KEY AUTOINCREMENT, code text, title text, desc text, keyboard TEXT, disable boolean, selkey TEXT, endkey TEXT, spacestyle TEXT)"]
        for (title, desc) in im {
            sql.append("INSERT INTO im(code,title,desc) VALUES('\(table)','\(title)','\(desc.replacingOccurrences(of: "'", with: "''"))')")
        }
        if oldRows { sql.append("CREATE TABLE old_rows(code TEXT NOT NULL, word TEXT NOT NULL, PRIMARY KEY(code, word)) WITHOUT ROWID") }
        try Database.sql(file, sql)
        return file
    }

    private func source(_ table: String, _ id: String? = nil) throws -> MacTables.Source {
        try XCTUnwrap(MacTables.sources(table).first { $0.id == id ?? table })
    }

    private func download(_ source: MacTables.Source, preserveLearning: Bool = true) {
        page.download(source, preserveLearning: preserveLearning)
        wait("downloaded") { page.busy == nil || page.question != nil }
        if page.question != nil {
            page.replaceTable()
            wait("replaced") { page.busy == nil }
        }
    }

    private let others = ["array_ext_b", "array_ext_cd", "array_ext_ej", "array_special", "array_shortcode",
                          "array_phrase", "array40", "phonetic_symbol"]

    private func counts(_ tables: [String]) throws -> [String?] {
        try tables.map { try value("SELECT count(*) FROM \($0)") }
    }

    func testTheListIsThatOfTheIPad() {
        XCTAssertEqual(MacTables.sources("phonetic").map(\.id), ["phonetic"])
        XCTAssertEqual(MacTables.sources("array").map(\.id), ["array"])
        XCTAssertEqual(MacTables.sources("cj").map(\.id), ["cj"])
        XCTAssertEqual(MacTables.sources("dayi").map(\.id), ["dayi", "dayiuni", "dayiunip"])
    }

    func testADownloadKeepsTheTablesTheKeysAndTheRowsOfTheMac() throws {
        try tableFile("lime7/array.limedb", table: "array",
                      im: ["name": "行列30", "imkeys": "abcdefghijklmnopqrstuvwxyz./;,", "version": "test-array"])
        try Database.sql(files.appendingPathComponent("lime7/array.limedb"),
                         ["INSERT INTO array(code,word,score,basescore) VALUES('zzzz','新',0,0)"])
        try value("INSERT INTO array(code,word,score,basescore) VALUES('qqqq','我的',7,0)")
        let before = try counts(others + ["ngram"])

        download(try source("array"))

        XCTAssertNil(page.message["array"])
        XCTAssertEqual(try value("SELECT count(*) FROM array WHERE code='zzzz' AND word='新'"), "1")
        XCTAssertEqual(try value("SELECT score FROM array WHERE code='qqqq' AND word='我的'"), "7")
        XCTAssertEqual(try counts(others + ["ngram"]), before)
        for title in ["imkeys", "imkeynames", "selkey"] {
            XCTAssertEqual(try key("array", title), try key("array", title, in: seed), title)
        }
        XCTAssertEqual(page.installed["array"]?.version, "test-array")
    }

    func testADownloadBringsTheTablesThatTypingReads() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        for name in ["array", "phonetic"] {
            try FileManager.default.copyItem(at: root.appendingPathComponent("Database/lime7/\(name).limedb"),
                                             to: files.appendingPathComponent("lime7/\(name).limedb"))
        }
        for table in ["array_shortcode", "array_special", "array_phrase", "phonetic_symbol"] {
            try value("DROP TABLE IF EXISTS \(table)")
            try value("DELETE FROM im WHERE code='\(table)'")
        }
        // A 特別碼 table of the user.
        try value("CREATE TABLE array_special(_id INTEGER PRIMARY KEY AUTOINCREMENT, code text, position integer, word text)")
        try value("INSERT INTO array_special(code,position,word) VALUES('qq',1,'我')")

        download(try source("array"))
        download(try source("phonetic"))

        XCTAssertNil(page.message["array"])
        XCTAssertNil(page.message["phonetic"])
        XCTAssertEqual(try counts(["array_shortcode", "array_special", "array_phrase", "phonetic_symbol"]),
                       ["9300", "1", "60368", "1141"])
        // Without a table of the user, the next download brings the supplied 特別碼.
        try value("DELETE FROM array_special")
        download(try source("array"))
        XCTAssertEqual(try counts(["array_special"]), ["394"])

        let typed = try Model(file: database)
        let client = FakeClient()
        var notices: [String] = []
        func document(_ method: InputMethod, only: Bool = false) -> Document {
            var options = Options()
            options.method = method
            options.arraySpecialOnly = only
            options.suggestNext = false
            client.text = ""
            client.marked = ""
            notices = []
            let doc = Document(model: typed, next: nil, options: options) { _ in }
            doc.notice = { notices.append($0) }
            return doc
        }
        func type(_ keys: String, _ doc: Document) {
            for key in keys { doc.handle(key == " " ? .space : .character(key), client: client) }
        }

        // 簡碼: the list of one key.
        var doc = document(.array)
        type("a", doc)
        XCTAssertEqual(doc.page?.words, typed.words("array_shortcode", "a"))
        XCTAssertEqual(doc.page?.words.isEmpty, false)
        // 詞庫.
        doc = document(.array)
        type(",,,'", doc)
        XCTAssertEqual(client.text, "米糕")
        // 特別碼: the hint, and 僅接受輸入特別碼.
        doc = document(.array)
        type("z 2", doc)
        XCTAssertEqual(client.text, "大")
        XCTAssertEqual(notices, ["特別碼  1- 8-"])
        doc = document(.array, only: true)
        type("z 2", doc)
        XCTAssertEqual(client.text, "")
        XCTAssertEqual(notices, ["特別碼  1- 8-"])
        // 注音 symbols, and none with Caps Lock.
        doc = document(.phonetic)
        type("`", doc)
        XCTAssertEqual(doc.page?.words.first, "「")
        doc = document(.phonetic)
        doc.capsLock = true
        XCTAssertFalse(doc.handle(.character("`"), client: client))
        XCTAssertNil(doc.page)
    }

    func testADownloadKeepsTheEndKeysOfTheMac() throws {
        try tableFile("lime7/phonetic.limedb", table: "phonetic",
                      im: ["imkeys": "1q[]", "imkeynames": "ㄅ|ㄆ|「|」", "endkey": "3467[]", "version": "test-phonetic"],
                      oldRows: false, rows: "SELECT code,code3r,word,related,score,basescore FROM seed.TABLE LIMIT 1000")
        download(try source("phonetic"))

        XCTAssertNil(page.message["phonetic"])
        XCTAssertEqual(try value("SELECT count(*) FROM phonetic"), "1000")
        XCTAssertEqual(try key("phonetic", "endkey"), "3467")
        XCTAssertEqual(try key("phonetic", "imkeynames"), try key("phonetic", "imkeynames", in: seed))
    }

    func testAFailedDownloadKeepsThePresentTable() throws {
        let before = try counts(["cj", "im"])
        let file = files.appendingPathComponent("lime7/cj.limedb")
        // No file, a page of an error, a database without the table, and an empty table.
        let cases: [() throws -> Void] = [
            {},
            { try Data("<html>Not Found</html>".utf8).write(to: file) },
            { try self.tableFile("lime7/cj.limedb", table: "other", im: [:], rows: "SELECT 'a',NULL,'a',NULL,0,0") },
            { try self.tableFile("lime7/cj.limedb", table: "cj", im: [:], rows: "SELECT code,code3r,word,related,score,basescore FROM seed.TABLE LIMIT 0") }
        ]
        for (number, make) in cases.enumerated() {
            try? FileManager.default.removeItem(at: file)
            try make()
            download(try source("cj"))
            XCTAssertNotNil(page.message["cj"], "case \(number)")
            XCTAssertEqual(try counts(["cj", "im"]), before, "case \(number)")
        }
    }

    func testAnUpdateIsOnlyForAnOlderSuppliedTable() throws {
        page.refresh()
        // The 倉頡 table of the Mac is newer than the file on the table branch.
        XCTAssertEqual(page.installed["cj"]?.hasUpdate, false)
        XCTAssertEqual(page.installed["array"]?.hasUpdate, false)

        try value("UPDATE im SET desc='v2026-1.0-20260329' WHERE code='array' AND title='version'")
        page.refresh()
        XCTAssertEqual(page.installed["array"]?.hasUpdate, true)

        try value("UPDATE im SET desc='my own table' WHERE code='array' AND title='source'")
        try value("UPDATE im SET desc='1' WHERE code='array' AND title='version'")
        page.refresh()
        XCTAssertEqual(page.installed["array"]?.hasUpdate, false)
    }

    func testARemovalTakesOnlyTheOneTableAndDayiStaysRemoved() throws {
        let before = try counts(others + ["cj", "ngram"])
        for table in ["dayi", "phonetic", "array"] {
            page.remove(table, preserveLearning: true)
            XCTAssertNil(page.message[table])
            XCTAssertNil(page.installed[table])
        }
        XCTAssertEqual(try counts(others + ["cj", "ngram"]), before)
        // The next start must not put 大易 back.
        _ = try Database.prepare(seed: seed, directory: folder)
        XCTAssertEqual(try value("SELECT count(*) FROM dayi"), "0")
        // 行列40 still has its table.
        XCTAssertEqual(try Model(file: database).availableInputMethods, [.array, .cj])
    }

    func testADownloadAfterARemovalInstallsFromAZipFile() throws {
        let file = try tableFile("dayi.db", table: "dayi", im: ["name": "大易輸入法", "source": "dayi"], oldRows: false)
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.arguments = ["-q", "-j", files.appendingPathComponent("dayi.zip").path, file.path]
        try zip.run()
        zip.waitUntilExit()
        XCTAssertEqual(zip.terminationStatus, 0)
        // The import takes no row without a word. The supplied table has some.
        let rows = try value("SELECT count(*) FROM dayi WHERE code <> '' AND word <> ''")

        // A table that is off stays off, also when its file has no list of earlier rows.
        page.setOn("dayi", false)
        download(try source("dayi"))
        XCTAssertNil(page.message["dayi"])
        XCTAssertEqual(page.installed["dayi"]?.isOn, false)

        page.remove("dayi", preserveLearning: true)
        download(try source("dayi"))
        XCTAssertNil(page.message["dayi"])
        XCTAssertEqual(try value("SELECT count(*) FROM dayi"), rows)
        XCTAssertEqual(page.installed["dayi"]?.isOn, true)
    }

    func testAReplacementAsksForEveryTableWithoutOldRowsAndKeepingItChangesNothing() throws {
        try tableFile("lime7/array.limedb", table: "array", im: ["version": "new"], oldRows: false,
                      rows: "SELECT code,code3r,word,related,score,basescore FROM seed.TABLE LIMIT 100")
        page.refresh()
        let before = try counts(["array", "im"])

        page.download(try source("array"), preserveLearning: true)
        wait("asked") { page.question != nil || page.busy == nil }
        XCTAssertEqual(page.question?.source.table, "array")
        XCTAssertEqual(try counts(["array", "im"]), before, "not before the answer")
        let file = try XCTUnwrap(page.question?.file)
        page.keepTable()
        XCTAssertNil(page.question)
        XCTAssertNil(page.busy)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(try counts(["array", "im"]), before)

        page.download(try source("array"), preserveLearning: true)
        wait("asked") { page.question != nil || page.busy == nil }
        page.replaceTable()
        wait("replaced") { page.busy == nil }
        XCTAssertNotEqual(try counts(["array", "im"]), before)

        // Nothing to lose without a table, and a file with old_rows keeps the rows of the user.
        page.remove("array", preserveLearning: true)
        page.download(try source("array"), preserveLearning: true)
        wait("installed") { page.question != nil || page.busy == nil }
        XCTAssertNil(page.question)
        try tableFile("lime7/cj.limedb", table: "cj", im: [:])
        page.download(try source("cj"), preserveLearning: true)
        wait("replaced") { page.question != nil || page.busy == nil }
        XCTAssertNil(page.question)
    }

    /// A1: what the alert of 移除 promises, and the same for a replacement of a table without `old_rows`.
    func testPickedRowsOfTheUserComeBackAfterARemovalAndAReplacement() throws {
        try tableFile("lime7/array.limedb", table: "array", im: ["version": "new"], oldRows: false)
        let mine = "SELECT score FROM array WHERE code='qqqq' AND word='我的'"
        try value("INSERT INTO array(code,word,score,basescore) VALUES('qqqq','我的',7,0)")
        page.refresh()

        page.remove("array", preserveLearning: true)
        XCTAssertNil(page.message["array"])
        XCTAssertNil(try value(mine))
        XCTAssertEqual(try value("SELECT count(*) FROM array_user WHERE word='我的'"), "1")
        download(try source("array"))
        XCTAssertNil(page.message["array"])
        XCTAssertEqual(try value(mine), "7")

        download(try source("array"))
        XCTAssertEqual(try value(mine), "7")

        page.remove("array", preserveLearning: false)
        download(try source("array"), preserveLearning: true)
        XCTAssertNil(try value(mine))
    }

    /// Through `changeDatabase`: the input method follows at once.
    func testAMethodThatIsOffLeavesTheMenu() throws {
        UserDefaults.standard.set("cj", forKey: PreferenceKey.method)
        let queue = DispatchQueue(label: "org.limeime.tests.methods")
        LimeInputController.load(seed: seed, directory: folder, queue: queue, failed: { XCTFail("not prepared") })
        wait("ready") { LimeInputController.database != nil }
        queue.sync {}
        let page = MethodsModel()
        page.refresh()
        XCTAssertEqual(Preferences.options.method, .cj)

        page.setOn("cj", false)
        wait("written") { page.busy == nil }

        XCTAssertNil(page.message["cj"])
        XCTAssertEqual(page.installed["cj"]?.isOn, false)
        XCTAssertEqual(Preferences.offMethods, [.cj])
        XCTAssertEqual(Preferences.options.method, .phonetic)
        XCTAssertFalse(LimeInputController().menu().items.map(\.title).contains("倉頡"))
        // The settings of a method that is off can still be changed.
        XCTAssertEqual(Preferences.availableMethod(.cj), .cj)

        page.setOn("cj", true)
        wait("written") { page.busy == nil }
        XCTAssertEqual(Preferences.offMethods, [])
        XCTAssertTrue(LimeInputController().menu().items.map(\.title).contains("倉頡"))
    }
}
