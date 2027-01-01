import XCTest
import AppKit
import Carbon
import SQLite3
import ZIPFoundation
@testable import LimeIME
@testable import LIME
@testable import LimeMacCore

/// Item 206, part 3: what the 資料庫 page does, without its panels.
final class DatabasePageTests: Fixture {
    private var seed: URL!
    private var settings: [String: Any] = [:]
    private var domain = ""
    private let queue = DispatchQueue(label: "org.limeime.tests.database-page")
    private let secureInput = LimeInputController.secureInput
    private let simplified = Preferences.key(PreferenceKey.simplified, .phonetic)

    override func setUpWithError() throws {
        try super.setUpWithError()
        model = nil
        seed = folder.appendingPathComponent("seed.db")
        try FileManager.default.copyItem(at: database, to: seed)
        domain = Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName
        settings = UserDefaults.standard.persistentDomain(forName: domain) ?? [:]
        LimeInputController.resetModes()
        LimeInputController.secureInput = { false }
        LimeInputController.load(seed: seed, directory: folder, queue: queue, failed: { XCTFail("not prepared") })
        wait("ready") { LimeInputController.database != nil }
        queue.sync {}
        DatabaseActions.queue = queue
        LimeInputController.showRecovery = {}
    }

    override func tearDownWithError() throws {
        queue.sync {}
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        DatabaseActions.queue = .global(qos: .userInitiated)
        UserDefaults.standard.setPersistentDomain(settings, forName: domain)
        LimeInputController.secureInput = secureInput
        LimeInputController.database = nil
        LimeInputController.seed = nil
        try super.tearDownWithError()
    }

    private func wait(_ what: String, _ done: () -> Bool) {
        let limit = Date().addingTimeInterval(120)
        while !done(), Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(done(), what)
    }

    private func run(_ what: String, _ action: (@escaping (Error?) -> Void) -> Void) -> Error? {
        var result: Error??
        action { result = .some($0) }
        wait(what) { result != nil }
        return result ?? nil
    }

    private func add(_ word: String, to file: URL, table: String = "phonetic") throws {
        try Database.sql(file, ["INSERT INTO \(table) (code, word, score, basescore) VALUES ('zzzz', '\(word)', 0, 0)"])
    }

    private func added(in file: URL, table: String = "phonetic") throws -> Set<String> {
        let words = try Database.sql(file, ["SELECT group_concat(word) FROM \(table) WHERE code='zzzz'"]) ?? ""
        return Set(words.split(separator: ",").map(String.init))
    }

    private func backup(_ name: String = "backup.zip") throws -> URL {
        let file = folder.appendingPathComponent(name)
        XCTAssertNil(run("backed up") { DatabaseActions.backup(to: file, completion: $0) })
        return file
    }

    private func restore(_ file: URL) throws -> Error? {
        let kind = try MacDatabasePackage.kind(of: file)
        return run("restored") { DatabaseActions.restore(file, kind: kind, completion: $0) }
    }

    private func zip(_ name: String, _ entries: [String: Data]) throws -> URL {
        let file = folder.appendingPathComponent(name)
        let archive = try Archive(url: file, accessMode: .create)
        for (path, data) in entries {
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count), compressionMethod: .deflate,
                                 provider: { position, size in data.subdata(in: Int(position)..<Int(position) + size) })
        }
        return file
    }

    private func manifest(_ fields: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["kind": "full-backup"].merging(fields) { _, other in other })
    }

    /// The input method learns 妳 and keeps lime.db open.
    private func learnAWord() throws -> (LimeInputController, TestHost) {
        let host = TestHost(), controller = LimeInputController()
        func press(_ code: Int, _ characters: String) throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: 0, context: nil, characters: characters, charactersIgnoringModifiers: characters,
                isARepeat: false, keyCode: UInt16(code)))
            XCTAssertTrue(controller.handle(event, client: host))
        }
        for (code, key) in [(kVK_ANSI_S, "s"), (kVK_ANSI_U, "u"), (kVK_ANSI_3, "3"), (kVK_ANSI_C, "c"),
                            (kVK_ANSI_L, "l"), (kVK_ANSI_3, "3"), (kVK_Home, "\u{F729}"), (kVK_DownArrow, "\u{F701}")] {
            try press(code, key)
        }
        let document = try XCTUnwrap(controller.document)
        let page = try XCTUnwrap(document.page)
        document.click(try XCTUnwrap(page.words.firstIndex(of: "妳")), revision: page.revision, client: host.makeClient())
        controller.commitComposition(host)
        XCTAssertEqual(host.text, "妳好")
        // A code stays open, so the input method keeps its connection, and no other close moves the log into lime.db.
        try press(kVK_ANSI_S, "s")
        try press(kVK_ANSI_U, "u")
        let log = try FileManager.default.attributesOfItem(atPath: database.path + "-wal")[.size] as? Int
        XCTAssertGreaterThan(log ?? 0, 0, "the word is in the log")
        return (controller, host)
    }

    private func learned(in package: URL, _ entry: String) throws -> Int32 {
        let archive = try Archive(url: package, accessMode: .read)
        let file = folder.appendingPathComponent("read-" + UUID().uuidString + ".db")
        _ = try archive.extract(try XCTUnwrap(archive[entry]), to: file)
        model = try Model(file: file)
        defer { model = nil }
        return uses("@su3", "妳")
    }

    func testABackupOfThePageHasTheWordJustLearned() throws {
        chooseSmartPhonetic()
        let session = try learnAWord()
        XCTAssertGreaterThan(try learned(in: try backup(), "databases/lime.db"), 0)
        withExtendedLifetime(session) {}
    }

    func testABackupOfTheDataLayerHasTheWordJustLearned() throws {
        chooseSmartPhonetic()
        let session = try learnAWord()
        let file = folder.appendingPathComponent("data.zip")
        try DBServer(_testDatabaseDirectory: folder).backupDatabase(uri: file)
        XCTAssertGreaterThan(try learned(in: file, "lime.db"), 0)
        withExtendedLifetime(session) {}
    }

    /// The tear-down restores the settings of the test process.
    private func chooseSmartPhonetic() {
        UserDefaults.standard.set("phonetic", forKey: PreferenceKey.method)
        UserDefaults.standard.set("smart", forKey: Preferences.key(PreferenceKey.selection, .phonetic))
        UserDefaults.standard.set(2, forKey: Preferences.key(PreferenceKey.charsetScope, .phonetic))
    }

    func testARestoreBringsBackTheDataAndTheSettingsAndKeepsASafetyBackup() throws {
        try add("甲", to: database)
        UserDefaults.standard.set(true, forKey: simplified)
        let file = try backup()
        XCTAssertEqual(try MacDatabasePackage.kind(of: file), .replace)
        try Database.sql(database, ["DELETE FROM phonetic WHERE code='zzzz'"])
        try add("乙", to: database)
        UserDefaults.standard.set(false, forKey: simplified)

        XCTAssertNil(try restore(file))
        XCTAssertEqual(try added(in: database), ["甲"])
        XCTAssertTrue(UserDefaults.standard.bool(forKey: simplified))
        let safety = SafetyBackup.list(of: database)
        XCTAssertEqual(safety.count, 1)
        // The safety backup has what the restore replaced.
        XCTAssertNil(try restore(try XCTUnwrap(safety.first)))
        XCTAssertEqual(try added(in: database), ["乙"])
    }

    func testOnlyTheNewestThreeSafetyBackupsStay() throws {
        let file = try backup()
        var first: URL?
        for _ in 0..<4 {
            XCTAssertNil(try restore(file))
            first = first ?? SafetyBackup.list(of: database).first
        }
        XCTAssertEqual(SafetyBackup.list(of: database).count, 3)
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(first).path))
    }

    func testTheSafetyBackupJustMadeStaysWhenTheClockGoesBack() throws {
        let now = Date()
        for second in 0..<3 {
            _ = try SafetyBackup.write(of: database, settings: nil, date: now.addingTimeInterval(Double(second)))
        }
        let oldest = try XCTUnwrap(SafetyBackup.list(of: database).first)
        let newest = try SafetyBackup.write(of: database, settings: nil, date: now.addingTimeInterval(-86400))
        SafetyBackup.trim(of: database)
        XCTAssertTrue(FileManager.default.fileExists(atPath: newest.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldest.path))
        XCTAssertEqual(SafetyBackup.list(of: database).count, 3)
    }

    /// The row of the 注音 keyboard in the lime.db of a backup.
    private func keyboard(afterBackup name: String) throws -> String? {
        let archive = try Archive(url: try backup(name), accessMode: .read)
        let file = folder.appendingPathComponent(name + ".db")
        _ = try archive.extract(try XCTUnwrap(archive["databases/lime.db"]), to: file)
        return try Database.sql(file, ["SELECT keyboard FROM im WHERE code='phonetic' AND title='keyboard'"])
    }

    func testTheKeyboardRowOfABackupFitsTheTypeThatItSays() throws {
        UserDefaults.standard.removeObject(forKey: SettingsBackup.layoutKey)
        UserDefaults.standard.set(0, forKey: Preferences.key(PreferenceKey.phoneticKeyboard, .phonetic))
        try Database.sql(database, ["DELETE FROM im WHERE code='phonetic' AND title='keyboard'",
            "INSERT INTO im (code, title, desc, keyboard) VALUES ('phonetic', 'keyboard', 'x', 'phoneticet41')"])
        XCTAssertEqual(try keyboard(afterBackup: "standard.zip"), "phonetic")
        UserDefaults.standard.set(["type": "hsu", "mac": 0] as [String: Any], forKey: SettingsBackup.layoutKey)
        XCTAssertEqual(try keyboard(afterBackup: "hsu.zip"), "limenum")
    }

    /// #447. Any other file beside the chosen one needs a longer path than this folder allows.
    func testABackupNeedsNoOtherFileBesideTheChosenOne() throws {
        var deep = folder.resolvingSymlinksInPath()
        while deep.path.utf8.count < 780 { deep.appendPathComponent(String(repeating: "d", count: 200)) }
        deep.appendPathComponent(String(repeating: "d", count: 990 - deep.path.utf8.count - 1))
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        let file = deep.appendingPathComponent("a.zip")
        XCTAssertNil(run("backed up") { DatabaseActions.backup(to: file, completion: $0) })
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: deep.path), ["a.zip"])
    }

    func testAMessageNamesWhatFailed() throws {
        let file = try backup()
        let damaged = try zip("damaged.zip", ["databases/lime.db": Data("not a database".utf8)])
        let chosen = try XCTUnwrap(try restore(damaged)).localizedDescription
        XCTAssertTrue(chosen.contains("備份檔"), chosen)
        XCTAssertFalse(chosen.contains("安全備份"), chosen)

        let nowhere = folder.appendingPathComponent("no-folder/backup.zip")
        let output = try XCTUnwrap(run("refused") { DatabaseActions.backup(to: nowhere, completion: $0) }).localizedDescription
        XCTAssertTrue(output.hasPrefix("無法寫入備份檔"), output)

        // A file where the folder of the safety backups belongs.
        try? FileManager.default.removeItem(at: SafetyBackup.folder(of: database))
        try Data().write(to: SafetyBackup.folder(of: database))
        for error in [try restore(file)] {
            let text = try XCTUnwrap(error).localizedDescription
            XCTAssertTrue(text.hasPrefix("無法建立安全備份"), text)
        }
    }

    func testAFailedRestoreKeepsTheDataAndTheOlderSafetyBackups() throws {
        let file = try backup()
        for _ in 0..<3 { XCTAssertNil(try restore(file)) }
        let before = SafetyBackup.list(of: database)
        try add("甲", to: database)
        let damaged = try zip("damaged.zip", ["databases/lime.db": Data("not a database".utf8)])

        XCTAssertNotNil(try restore(damaged))
        XCTAssertEqual(try added(in: database), ["甲"])
        XCTAssertEqual(SafetyBackup.list(of: database), before)
    }

    private func damage(_ file: URL) throws {
        for suffix in ["-wal", "-shm", "-journal"] { try? FileManager.default.removeItem(atPath: file.path + suffix) }
        try Data(repeating: 7, count: 20_000).write(to: file)
    }

    /// lime.db as at a start: the words of the added rows, and the notice.
    private func start() throws -> (words: Set<String>, notice: String?) {
        UserDefaults.standard.removeObject(forKey: PendingSettings.noticeKey)
        let file = try LimeInputController.openDatabase(seed: seed, directory: folder)
        XCTAssertFalse(Database.damaged(file))
        return (try added(in: file), UserDefaults.standard.string(forKey: PendingSettings.noticeKey))
    }

    private func keptFiles() throws -> Int {
        try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0.hasPrefix("lime.db.damaged-") && !$0.hasSuffix("-wal") && !$0.hasSuffix("-shm") }.count
    }

    /// #456: the newest good copy, else the next older one, else the supplied database. The damaged files stay.
    func testADamagedDatabaseGetsTheNewestGoodSafetyBackup() throws {
        try add("甲", to: database)
        _ = try SafetyBackup.write(of: database, settings: nil)
        try add("乙", to: database)
        let newest = try SafetyBackup.write(of: database, settings: nil)

        try damage(database)
        var result = try start()
        XCTAssertEqual(result.words, ["甲", "乙"])
        XCTAssertTrue(result.notice?.contains("的安全備份") == true, String(describing: result.notice))
        XCTAssertEqual(try keptFiles(), 1)

        try Data("damaged".utf8).write(to: newest)
        try damage(database)
        result = try start()
        XCTAssertEqual(result.words, ["甲"])
        XCTAssertEqual(try keptFiles(), 2)

        try FileManager.default.removeItem(at: SafetyBackup.folder(of: database))
        try damage(database)
        result = try start()
        XCTAssertEqual(result.words, [])
        XCTAssertTrue(result.notice?.contains("內建的預設資料庫") == true, String(describing: result.notice))
        XCTAssertEqual(try keptFiles(), 3)
    }

    func testTheDatabasePageHasNoButtonForTheDefaultDatabase() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let page = try String(contentsOf: root.appendingPathComponent("LimeIME-iOS/LimeSettings/Views/DBManagerView.swift"),
                              encoding: .utf8)
        XCTAssertFalse(page.contains("還原預設資料庫"))
        XCTAssertTrue(page.contains("顯示安全備份"))
        XCTAssertTrue(page.contains("MacSettings.showSafetyBackups()"))
    }

    /// Neither the new lime.db nor the old one opens: the safety backup is the only good copy.
    func testTheSafetyBackupStaysIfLimeDbDoesNotOpenAfterARestore() throws {
        let file = try backup()
        let kind = try MacDatabasePackage.kind(of: file)
        let live: URL = database
        let error = run("failed") { completion in
            DatabaseActions.restore(file, kind: kind, step: { step in
                guard step == .renamed else { return }
                // A folder with a file in it: it does not open, and no file can be renamed onto it.
                try FileManager.default.removeItem(at: live)
                try FileManager.default.createDirectory(at: live, withIntermediateDirectories: false)
                try Data().write(to: live.appendingPathComponent("in"))
            }, completion: completion)
        }
        XCTAssertEqual(SafetyBackup.list(of: live).count, 1)
        XCTAssertTrue(try XCTUnwrap(error).localizedDescription.contains("安全備份保留在"))
    }

    /// lime.db stays busy, so a word that waits cannot be written: no backup, and the page says why.
    func testABackupFailsIfAWaitingWordCannotBeWritten() throws {
        chooseSmartPhonetic()
        var lock: OpaquePointer?
        XCTAssertEqual(sqlite3_open(database.path, &lock), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(lock, "BEGIN IMMEDIATE", nil, nil, nil), SQLITE_OK)
        defer { sqlite3_close(lock) }
        let used = try Model(file: database)
        LearningQueue.shared.save(Learning(records: [(context: "", word: "等待詞")], wordCount: 1), to: used)
        XCTAssertFalse(LearningQueue.shared.isEmpty)
        let file = folder.appendingPathComponent("busy.zip")
        let error = run("refused") { DatabaseActions.backup(to: file, completion: $0) }
        XCTAssertTrue(try XCTUnwrap(error).localizedDescription.contains("資料庫使用中"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(sqlite3_exec(lock, "ROLLBACK", nil, nil, nil), SQLITE_OK)
        wait("written") { LearningQueue.shared.isEmpty }
    }

    /// The time that keys are held, with the complete lime.db and an open code that is typed again.
    func testTheKeysAreHeldForAtMostThreeTenthsOfASecondByEachChange() throws {
        chooseSmartPhonetic()
        let host = TestHost()
        let session = LimeInputController()
        defer { session.commitComposition(host) }
        func open() throws {
            session.commitComposition(host)
            for (code, key) in [(kVK_ANSI_S, "s"), (kVK_ANSI_U, "u")] {
                let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: 0, context: nil, characters: key, charactersIgnoringModifiers: key,
                    isARepeat: false, keyCode: UInt16(code)))
                XCTAssertTrue(session.handle(event, client: host))
            }
        }
        func report(_ name: String) {
            let size = ((try? FileManager.default.attributesOfItem(atPath: database.path))?[.size] as? Int) ?? 0
            print("MEASURE keys held, \(name): \(String(format: "%.3f", LimeInputController.lastHold)) s, lime.db \(size) bytes")
            XCTAssertLessThan(LimeInputController.lastHold, 0.3, name)
        }

        let own = try backup("own.zip")
        let archive = try Archive(url: own, accessMode: .read)
        var entries: [String: Data] = [:]
        for entry in archive where entry.type == .file {
            var data = Data()
            _ = try archive.extract(entry) { data.append($0) }
            if entry.path == "manifest.json" {
                var root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
                root["product"] = "DIME"
                data = try JSONSerialization.data(withJSONObject: root)
            }
            entries[entry.path] = data
        }
        let dime = try zip("dime.zip", entries)

        try open()
        XCTAssertNil(try restore(dime))
        report("合併")
        try open()
        XCTAssertNil(try restore(own))
        report("還原")

        let file = folder.appendingPathComponent("array.limedb")
        XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: nil))
        try Database.sql(file, ["ATTACH '\(seed.path.replacingOccurrences(of: "'", with: "''"))' AS seed",
            "CREATE TABLE array(_id INTEGER PRIMARY KEY AUTOINCREMENT, code text, code3r text, word text, related text, score integer, basescore integer)",
            "INSERT INTO array(code,code3r,word,related,score,basescore) SELECT code,code3r,word,related,score,basescore FROM seed.array"])
        let source = try XCTUnwrap(MacTables.sources("array").first)
        let prepared = try MacTables.prepare(file, table: "array")
        defer { try? FileManager.default.removeItem(at: prepared.deletingLastPathComponent()) }
        try open()
        XCTAssertNil(run("downloaded") { done in
            LimeInputController.changeDatabase(queue: self.queue, write: {
                try MacTables.install(prepared, source, preserveLearning: true, into: $0)
            }, completion: done)
        })
        report("下載")
        try open()
        XCTAssertNil(run("removed") { done in
            LimeInputController.changeDatabase(queue: self.queue, write: {
                try MacTables.remove("array", preserveLearning: true, from: $0)
            }, completion: done)
        })
        report("移除")
    }

    /// #455. In the app the input method and `DBServer.shared` have the same folder, so lime.db is loaded from the folder
    /// of the Mac host. Import into 自建 as the page does, type two words with it, then change lime.db in each way of the
    /// window, with typing before each change.
    func testLIMEDatabaseIsChangedAfterTypingAndAnImportIntoTheOwnTable() throws {
        chooseSmartPhonetic()
        MacSettingsHooks.install()
        let directory = MacDatabaseHost.standard
        try? FileManager.default.removeItem(at: directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        LimeInputController.database = nil
        LimeInputController.load(seed: seed, directory: directory, queue: queue, failed: { XCTFail("not prepared") })
        wait("ready") { LimeInputController.database != nil }
        queue.sync {}
        let live = try XCTUnwrap(LimeInputController.database)
        let host = TestHost(), controller = LimeInputController()
        defer { controller.commitComposition(host) }
        func type(_ keys: [(Int, String)] = [(kVK_ANSI_Q, "q"), (kVK_ANSI_A, "a"), (kVK_Space, " "),
                                              (kVK_ANSI_Q, "q"), (kVK_ANSI_B, "b"), (kVK_Space, " ")]) throws {
            for (code, key) in keys {
                let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: 0, context: nil, characters: key, charactersIgnoringModifiers: key,
                    isARepeat: false, keyCode: UInt16(code)))
                XCTAssertTrue(controller.handle(event, client: host))
            }
        }
        func page<T>(_ what: String, _ work: @escaping @MainActor () async -> T) throws -> T {
            var result: T?
            Task { @MainActor in result = await work() }
            wait(what) { result != nil }
            return try XCTUnwrap(result)
        }
        func succeeded<T>(_ what: String, _ result: Result<T, Error>) {
            if case .failure(let error) = result { XCTFail("\(what): \(error.localizedDescription)") }
        }

        try type([(kVK_ANSI_S, "s"), (kVK_ANSI_U, "u"), (kVK_ANSI_3, "3"), (kVK_Return, "\r")])
        let own = folder.appendingPathComponent("own.lime")
        try "@version@|test\nqa|甲\nqb|乙\n".write(to: own, atomically: true, encoding: .utf8)
        succeeded("import into 自建", try page("imported") {
            let result = await SetupImController().importTxtFile(url: own, tableName: "custom")
            registerOwnTable()
            return result
        })
        XCTAssertEqual(try Database.sql(live, ["SELECT keyboard FROM im WHERE code='custom' AND title='keyboard'"]), "limenum")

        UserDefaults.standard.set("custom", forKey: PreferenceKey.method)
        UserDefaults.standard.set("manual", forKey: Preferences.key(PreferenceKey.selection, .custom))
        try type()
        XCTAssertTrue(host.text.hasSuffix("甲乙"), host.text)
        succeeded("removal", try page("removed") { await ManageImController().clearTable(tableNick: "array", backupLearning: true) })
        try type()
        succeeded("a second removal", try page("removed again") {
            await ManageImController().clearTable(tableNick: "cj", backupLearning: false)
        })

        let file = folder.appendingPathComponent("array.limedb")
        XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: nil))
        try Database.sql(file, ["ATTACH '\(seed.path.replacingOccurrences(of: "'", with: "''"))' AS seed",
            "CREATE TABLE array(_id INTEGER PRIMARY KEY AUTOINCREMENT, code text, code3r text, word text, related text, score integer, basescore integer)",
            "INSERT INTO array(code,code3r,word,related,score,basescore) SELECT code,code3r,word,related,score,basescore FROM seed.array"])
        let source = try XCTUnwrap(MacTables.sources("array").first)
        let prepared = try MacTables.prepare(file, table: "array")
        defer { try? FileManager.default.removeItem(at: prepared.deletingLastPathComponent()) }
        try type()
        XCTAssertNil(run("downloaded") { done in
            LimeInputController.changeDatabase(queue: self.queue, write: {
                try MacTables.install(prepared, source, preserveLearning: true, into: $0)
            }, completion: done)
        }, "download")

        try type()
        succeeded("import", try page("imported again") { await SetupImController().importTxtFile(url: own, tableName: "cj") })

        try type()
        let saved = folder.appendingPathComponent("backup.zip")
        XCTAssertNil(run("backed up") { DatabaseActions.backup(to: saved, completion: $0) }, "backup")
        try type()
        XCTAssertNil(try restore(saved), "restore")
    }

    /// C3: the data is restored, and the page says that the settings are not.
    func testSettingsThatCannotBeRestoredAreSaid() throws {
        try add("甲", to: database)
        let file = try backup()
        try add("乙", to: database)
        let archive = try Archive(url: file, accessMode: .update)
        let entry = try XCTUnwrap(archive.first { $0.path.hasSuffix("lime_prefs.json") })
        let path = entry.path
        try archive.remove(entry)
        let data = Data("{\"schema\":9}".utf8)
        try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count), compressionMethod: .deflate,
                             provider: { position, size in data.subdata(in: Int(position)..<Int(position) + size) })
        let error = try restore(file)
        XCTAssertTrue(error is SettingsNotRestored, String(describing: error))
        XCTAssertEqual(try added(in: database), ["甲"])
    }

    /// C3: the process ends between the swap and the settings.
    func testTheSettingsOfARestoreAreOnTheDiskDuringTheSwapAndAStartAppliesThem() throws {
        UserDefaults.standard.set(true, forKey: simplified)
        let file = try backup()
        let pending = PendingSettings.file(of: database)
        var written: Data?
        XCTAssertNil(run("restored") {
            DatabaseActions.restore(file, kind: .replace, step: { step in if step == .renamed { written = try? Data(contentsOf: pending) } },
                                    completion: $0)
        })
        XCTAssertFalse(FileManager.default.fileExists(atPath: pending.path))
        let settings = try XCTUnwrap(written, "on the disk before the swap")

        UserDefaults.standard.set(false, forKey: simplified)
        try settings.write(to: pending)
        LimeInputController.database = nil
        LimeInputController.load(seed: seed, directory: folder, queue: queue, failed: { XCTFail("not prepared") })
        wait("ready") { LimeInputController.database != nil }
        XCTAssertTrue(UserDefaults.standard.bool(forKey: simplified))
        XCTAssertFalse(FileManager.default.fileExists(atPath: pending.path))
    }

    func testAPackageOfDIMEJoinsThePresentData() throws {
        // A package of lime-core whose manifest names DIME.
        try add("甲", to: database, table: "custom")
        let own = try backup("own.zip")
        let archive = try Archive(url: own, accessMode: .read)
        var entries: [String: Data] = [:]
        for entry in archive where entry.type == .file {
            var data = Data()
            _ = try archive.extract(entry) { data.append($0) }
            if entry.path == "manifest.json" {
                var root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
                root["product"] = "DIME"
                data = try JSONSerialization.data(withJSONObject: root)
            }
            // The backup was made with 繁轉簡 off, and its settings file says so.
            entries[entry.path] = data
        }
        let package = try zip("dime.zip", entries)
        XCTAssertEqual(try MacDatabasePackage.kind(of: package), .merge)
        try Database.sql(database, ["DELETE FROM custom WHERE code='zzzz'"])
        try add("乙", to: database)
        UserDefaults.standard.set(true, forKey: simplified)

        XCTAssertNil(try restore(package))
        XCTAssertTrue(UserDefaults.standard.bool(forKey: simplified), "a merge leaves the settings of the Mac")
        XCTAssertEqual(try added(in: database, table: "custom"), ["甲"])
        XCTAssertEqual(try added(in: database), ["乙"])
        XCTAssertNil(try restore(package))
        XCTAssertEqual(try added(in: database, table: "custom"), ["甲"], "a second merge changes nothing")
    }

    func testABackupOfAPhoneReplacesTheData() throws {
        let other = folder.appendingPathComponent("phone.db")
        try FileManager.default.copyItem(at: seed, to: other)
        try add("甲", to: other)
        let package = try zip("phone.zip", ["lime.db": try Data(contentsOf: other)])
        try add("乙", to: database)

        XCTAssertEqual(try MacDatabasePackage.kind(of: package), .replace)
        XCTAssertNil(try restore(package))
        XCTAssertEqual(try added(in: database), ["甲"])
    }

    func testATestVersionAndANewerFormatAreRefused() throws {
        let learning: [String: Any] = ["product": "LIME", "files": [["role": "learning"]]]
        let old = try zip("old.zip", ["manifest.json": try manifest(learning)])
        XCTAssertThrowsError(try MacDatabasePackage.kind(of: old)) {
            XCTAssertEqual($0.localizedDescription, "這是 LIME 7 測試版的備份，無法還原。原有資料沒有變更。")
        }
        let newer = try zip("newer.zip", ["manifest.json": try manifest(["format": 3, "product": "LIME"])])
        XCTAssertThrowsError(try MacDatabasePackage.kind(of: newer))
    }

    func testReadingAClosedDatabaseIsNoChange() throws {
        let file = folder.appendingPathComponent("wal.db")
        try FileManager.default.copyItem(at: seed, to: file)
        Database.useWAL(file)
        let before = Replacement.state(file)
        _ = try Database.sql(file, ["SELECT count(*) FROM phonetic"])
        XCTAssertEqual(Replacement.state(file), before)
        try add("甲", to: file)
        XCTAssertNotEqual(Replacement.state(file), before)
    }

    func testTheInputMenuOpensTheWindowWithTheTwoPages() {
        let titles = LimeInputController().menu().items.map(\.title)
        XCTAssertTrue(titles.contains("輸入法與資料庫…"))
        XCTAssertEqual([ManagementWindow.methodsTab, ManagementWindow.databaseTab], ["輸入法", "資料庫"])
    }
}
