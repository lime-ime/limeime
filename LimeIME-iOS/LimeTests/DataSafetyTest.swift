// DataSafetyTest.swift
// LimeTests
//
// Restore, backup and import must not lose the data of the user, also when the file is
// damaged, incomplete or of the wrong kind. The number in a test name groups
// the tests of one fault. Every test works in its own temporary directories.

import XCTest
import GRDB
import ZIPFoundation
@testable import LimeIME

final class DataSafetyTest: XCTestCase {
    // The test target compiles Shared as well. Without these names the tests would mix two copies.
    private typealias DBServer = LimeIME.DBServer
    private typealias SuppliedDatabase = LimeIME.SuppliedDatabase
    private typealias LimeDB = LimeIME.LimeDB
    private typealias SearchServer = LimeIME.SearchServer
    private typealias Mapping = LimeIME.Mapping
    private typealias TableSyncEngine = LimeIME.TableSyncEngine
    private typealias SyncMetaStore = LimeIME.SyncMetaStore
    private typealias ColdPublisher = LimeIME.ColdPublisher
    private typealias SyncPaths = LimeIME.SyncPaths
    private typealias DatabaseFile = LimeIME.DatabaseFile
    private typealias ExportRequest = LimeIME.ExportRequest
    private typealias ExportReceipt = LimeIME.ExportReceipt

    private var root: URL!
    private var coldDir: URL!
    private var hotDir: URL!
    private var server: DBServer! {
        // Otherwise every restore also brings the new related words of LIME.
        didSet { server?.defaultDatabaseURL = nil }
    }

    private var coldURL: URL { coldDir.appendingPathComponent("lime.db") }
    private var hotURL: URL { hotDir.appendingPathComponent("lime.db") }

    /// The file of the repository, without the language model
    private let shipped = RepositoryFiles.url("Database/lime.db")

    private let userTable = ["zzq|測試|7"]
    private let userRelated = ["萊加|0", "萊姆|9"]

    // MARK: - Set up

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("data-safety-\(UUID().uuidString)", isDirectory: true)
        coldDir = root.appendingPathComponent("app-group", isDirectory: true)
        hotDir = root.appendingPathComponent("hot", isDirectory: true)
        for dir in [coldDir!, hotDir!] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        server = DBServer(_testDatasource: try LimeDB(path: coldURL.path))
        try addUserData(to: coldURL)
        try assertUserDataComplete()
    }

    override func tearDownWithError() throws {
        waitForFirstStarts()
        ColdPublisher.testHook = nil
        server = nil
        // The first start can still make files in the background.
        let end = Date() + 10
        while (try? FileManager.default.removeItem(at: root)) == nil, FileManager.default.fileExists(atPath: root.path) {
            guard Date() < end else { return XCTFail("the folder of the test stays: \(root.path)") }
            Thread.sleep(forTimeInterval: 0.05)
        }
        try super.tearDownWithError()
    }

    // MARK: - Restore: faults 1, 2 and 4

    func testRestoreOfGoodBackupBringsTheDataBack() async throws {
        let backup = root.appendingPathComponent("backup.zip")
        try server.backupDatabase(uri: backup)
        try execute("DELETE FROM custom; DELETE FROM related", in: coldURL)

        let result = await makeController().restoreDB(from: backup)

        if case .failure(let error) = result { XCTFail("restore must work: \(error)") }
        try assertUserDataComplete()
    }

    /// The database of LIME until 6.1.38 has cj5, ecj and wb without an index, so an old backup has none either.
    func testRestoreOfAnOldBackupCreatesTheMissingCodeIndexes() throws {
        let shipped = RepositoryFiles.url("Database/lime.db")
        let indexes = "SELECT name FROM sqlite_master WHERE type = 'index' AND tbl_name IN ('cj5', 'ecj', 'wb') ORDER BY 1"
        XCTAssertEqual(try strings(indexes, in: shipped), [])

        try server.restoreDatabase(srcFilePath: zip("old.zip", [("lime.db", Data(contentsOf: shipped))]).path)

        XCTAssertEqual(try strings(indexes, in: coldURL), ["cj5_idx_code", "ecj_idx_code", "wb_idx_code"])
    }

    func testFault1RestoreWithWrongChecksumKeepsTheOldData() async throws {
        let backup = try zip("damaged.zip", [("lime.db", try otherLimeDatabase())])
        try flipByteInFirstEntry(of: backup, entry: "lime.db", offset: 20_000)
        try await assertRestoreRefused(backup)
    }

    func testFault1RestoreOfDamagedPackedDataKeepsTheOldData() async throws {
        let backup = root.appendingPathComponent("packed.zip")
        try server.backupDatabase(uri: backup)
        var packed = try Data(contentsOf: backup)
        packed.replaceSubrange(200..<2_200, with: noise(2_000))
        try await assertRestoreRefused(file("packed-damaged.zip", packed))
    }

    func testFault1RestoreOfCutOffZipKeepsTheOldData() async throws {
        let whole = try Data(contentsOf: zip("whole.zip", [("lime.db", try otherLimeDatabase())]))
        try await assertRestoreRefused(file("cut.zip", whole.prefix(whole.count / 2)))
    }

    func testErrorsOfTheZipLibraryAndOfAFullDiskHaveAClearText() {
        let full = DBServerError.writeFailed.localizedDescription
        let damaged = DBServerError.damagedArchive.localizedDescription
        let noSpace = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)
        XCTAssertEqual(DBServerError.forUser(Data.DataError.unwritableFile).localizedDescription, full)
        XCTAssertEqual(DBServerError.forUser(noSpace).localizedDescription, full)
        XCTAssertEqual(DBServerError.forUser(NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))).localizedDescription, full)
        XCTAssertEqual(DBServerError.forUser(Archive.ArchiveError.unreadableArchive).localizedDescription, damaged)
        XCTAssertEqual(DBServerError.forUser(DBServerError.databaseBusy).localizedDescription,
                       DBServerError.databaseBusy.localizedDescription)
    }

    func testFault2RestoreOfZipWithoutDatabaseKeepsTheOldData() async throws {
        try await assertRestoreRefused(zip("other.zip", [("readme.txt", Data("hello".utf8))]))
        try await assertRestoreRefused(zip("similar.zip", [("notlime.db", try otherLimeDatabase())]))
    }

    func testFault2RestoreOfDatabaseOfAnotherAppKeepsTheOldData() async throws {
        let foreign = try database("foreign.db", """
            CREATE TABLE notes (_id INTEGER PRIMARY KEY, body TEXT);
            INSERT INTO notes (body) VALUES (hex(randomblob(20000)));
            """)
        try await assertRestoreRefused(zip("foreign.zip", [("lime.db", foreign)]))
    }

    func testFault2RestoreOfEmptyDatabaseKeepsTheOldData() async throws {
        try await assertRestoreRefused(zip("empty.zip", [("lime.db", Data())]))
        try await assertRestoreRefused(zip("no-tables.zip", [("lime.db", try database("none.db", "PRAGMA user_version = 105"))]))
    }

    func testFault2RestoreOfFileThatIsNoDatabaseKeepsTheOldData() async throws {
        try await assertRestoreRefused(zip("noise.zip", [("lime.db", noise(20_000))]))
    }

    /// The controller checks this already. The server is the last gate before the file is replaced.
    func testFault2ServerItselfRefusesFileThatIsNoDatabase() throws {
        let backup = try zip("noise.zip", [("lime.db", noise(20_000))])
        XCTAssertThrowsError(try server.restoreDatabase(srcFilePath: backup.path))
        try assertUserDataComplete()
    }

    func testFault4RestoreOfNewerDatabaseVersionIsRefused() async throws {
        let newer = try zip("newer.zip", [("lime.db", try otherLimeDatabase(version: 106))])
        try await assertRestoreRefused(newer)
        XCTAssertThrowsError(try server.restoreDatabase(srcFilePath: newer.path))
        try assertUserDataComplete()
    }

    /// The two layouts of 2015. In both, user_score is the learned score.
    func testRestoreOfOldBackupsKeepsBothScores() async throws {
        for (supplied, sql) in [("score", "ALTER TABLE related DROP COLUMN basescore;"),
                                ("base_score", "ALTER TABLE related DROP COLUMN score;"
                                    + "ALTER TABLE related RENAME COLUMN basescore TO base_score;")] {
            let url = try file("old-\(supplied).db", otherLimeDatabase())
            try execute("DELETE FROM related; \(sql) ALTER TABLE related ADD COLUMN user_score INTEGER;"
                + "INSERT INTO related (pword, cword, \(supplied), user_score) VALUES ('舊', '詞', 5, 2);"
                + "PRAGMA user_version = 77", in: url)
            let backup = try zip("old-\(supplied).zip", [("databases/lime.db", Data(contentsOf: url))])
            let result = await makeController().restoreDB(from: backup)
            if case .failure(let error) = result { XCTFail("\(supplied): \(error)") }
            XCTAssertEqual(try strings("SELECT pword || cword || '|' || basescore || '|' || score FROM related", in: coldURL),
                           ["舊詞|5|2"], supplied)
        }
    }

    /// LIME for Android gave names with a slash at the start from 2015 to 2025.
    func testRestoreAcceptsTheNamesOfAllVersionsOfLime() async throws {
        for name in ["lime.db", "databases/lime.db", "/databases/lime.db"] {
            let result = await makeController().restoreDB(from: try zip("\(UUID()).zip", [(name, try otherLimeDatabase())]))
            if case .failure(let error) = result { XCTFail("\(name): \(error)") }
            XCTAssertEqual(try tableRows(coldURL), ["other|別|1"], name)
        }
    }

    /// Unpacked on a computer, perhaps by the browser, and packed again: the folder comes first in all names.
    func testRestoreAcceptsABackupThatWasPackedAgain() async throws {
        let settings = try XCTUnwrap(UserDefaults(suiteName: LIMEPreferenceManager.suiteName))
        let before = settings.string(forKey: "cj_im_reverselookup")
        defer { settings.set(before, forKey: "cj_im_reverselookup") }
        let manifest = Data(#"{"schema":1,"sourcePlatform":"android","preferences":{"cj_im_reverselookup":"dayi"}}"#.utf8)

        for (database, preferences) in [("LimeBackup/lime.db", "LimeBackup/preferences/lime_prefs.json"),
                                        ("備份/2026/databases/lime.db", "備份/2026/preferences/lime_prefs.json"),
                                        ("LimeBackup\\databases\\lime.db", "LimeBackup\\preferences\\lime_prefs.json")] {
            settings.removeObject(forKey: "cj_im_reverselookup")
            // The Mac adds the files that start with "._".
            let backup = try zip("\(UUID()).zip", [("__MACOSX/LimeBackup/._lime.db", noise(200)), (database, try otherLimeDatabase()),
                                                   ("__MACOSX/LimeBackup/preferences/._lime_prefs.json", noise(200)), (preferences, manifest)])
            let result = await makeController().restoreDB(from: backup)
            if case .failure(let error) = result { XCTFail("\(database): \(error)") }
            XCTAssertEqual(try tableRows(coldURL), ["other|別|1"], database)
            XCTAssertEqual(settings.string(forKey: "cj_im_reverselookup"), "dayi", preferences)
        }
    }

    /// LIME must not guess which of them the user wants.
    func testRestoreRefusesTwoDatabasesInOneFile() async throws {
        for names in [["lime.db", "old/lime.db"], ["databases/lime.db", "lime.db"], ["2025/lime.db", "2026/databases/lime.db"]] {
            let backup = try zip("\(UUID()).zip", names.map { ($0, try otherLimeDatabase()) })
            let result = await makeController().restoreDB(from: backup)
            assertFailure(result)
            if case .failure(let error) = result {
                XCTAssertTrue(error.localizedDescription.contains("兩個以上的 lime.db"), "\(names): \(error.localizedDescription)")
            }
            try assertUserDataComplete()
        }
    }

    // MARK: - Safety copies (#456)

    private var copies: [URL] { LimeIME.SafetyBackup.list(of: coldURL) }

    private func restoreOtherData() throws {
        try server.restoreDatabase(srcFilePath: zip("other-\(UUID().uuidString).zip", [("lime.db", try otherLimeDatabase())]).path)
    }

    func testRestoreMakesASafetyCopyThatBringsTheOldDataBackAndThreeStay() throws {
        try useNoModel()
        try restoreOtherData()
        XCTAssertEqual(copies.count, 1)
        let first = try XCTUnwrap(copies.first)
        try server.restoreDatabase(srcFilePath: first.path)
        XCTAssertEqual(try tableRows(coldURL), userTable, "the learned word is back")
        XCTAssertEqual(try relatedRows(coldURL), userRelated)
        try restoreOtherData()
        try restoreOtherData()
        XCTAssertEqual(copies.count, 3)
        XCTAssertFalse(copies.contains(first))
    }

    func testRefusedRestoreLeavesNoNewSafetyCopy() async throws {
        try useNoModel()
        try restoreOtherData()
        let before = copies
        let backup = try zip("good.zip", [("lime.db", try otherLimeDatabase())])
        let result = await FailingMove.whileMoving(to: coldURL) { await self.makeController().restoreDB(from: backup) }
        assertFailure(result)
        XCTAssertEqual(copies, before)
    }

    func testRestoreWithoutASafetyCopyDoesNotStart() async throws {
        // A file where the folder of the copies belongs.
        try Data().write(to: LimeIME.SafetyBackup.folder(of: coldURL))
        let result = await makeController().restoreDB(from: try zip("good.zip", [("lime.db", try otherLimeDatabase())]))
        guard case .failure(let error) = result else { return XCTFail("the restore started") }
        XCTAssertTrue(error.localizedDescription.contains("無法建立安全備份"), error.localizedDescription)
        try assertUserDataComplete()
    }

    func testDamagedDatabaseGetsTheNewestGoodSafetyCopyAndTheKeyboardTakesIt() throws {
        try useNoModel()
        let hotServer = try makeHotCopy()
        try restoreOtherData() // a copy of the data of the user
        try restoreOtherData() // a copy of the other data
        XCTAssertEqual(copies.count, 2)

        func damageAndStart() throws -> String? {
            waitForFirstStarts()
            server = nil
            for suffix in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: coldURL.path + suffix) }
            try noise(20_000).write(to: coldURL)
            server = DBServer(_testDatabaseDirectory: coldDir)
            let notice = server.foreignRestoreNotice()
            try engine(hotServer).scanAndApply(hasFullAccess: false)
            return notice
        }

        var notice = try damageAndStart()
        XCTAssertTrue(notice?.contains("的安全備份") == true, String(describing: notice))
        XCTAssertEqual(try tableRows(coldURL), ["other|別|1"])
        XCTAssertEqual(try tableRows(hotURL), ["other|別|1"], "the keyboard has the recovered data")
        XCTAssertTrue(FileManager.default.fileExists(atPath: coldURL.path + ".damaged"))

        try noise(100).write(to: try XCTUnwrap(copies.last))
        notice = try damageAndStart()
        XCTAssertEqual(try tableRows(coldURL), userTable, "the older copy")
        XCTAssertEqual(try tableRows(hotURL), userTable)
        XCTAssertTrue(FileManager.default.fileExists(atPath: coldURL.path + ".damaged2"))

        try FileManager.default.removeItem(at: LimeIME.SafetyBackup.folder(of: coldURL))
        notice = try damageAndStart()
        XCTAssertTrue(notice?.contains("內建的預設資料庫") == true, String(describing: notice))
        XCTAssertEqual(try tableRows(coldURL), [])
        XCTAssertEqual(try tableRows(hotURL), [])
        server.clearForeignRestoreNotice()
        XCTAssertNil(server.foreignRestoreNotice())
    }

    // MARK: - Failed move: fault 3

    func testFault3RestoreWithFailedMoveKeepsTheOldData() async throws {
        let backup = try zip("good.zip", [("lime.db", try otherLimeDatabase())])
        let epoch = try SyncMetaStore(databaseURL: coldURL).epochUUID()

        let result = await FailingMove.whileMoving(to: coldURL) {
            await self.makeController().restoreDB(from: backup)
        }

        assertFailure(result)
        try assertUserDataComplete()
        // A new epoch makes the keyboard replace its own data as well.
        XCTAssertEqual(try SyncMetaStore(databaseURL: coldURL).epochUUID(), epoch)
    }

    func testFault3KeyboardWithFailedMoveKeepsItsOldData() async throws {
        let hotServer = try makeHotCopy()
        try execute("INSERT INTO custom (code, word, score) VALUES ('hot', '熱', 3)", in: hotURL)
        let snapshot = try file("snapshot.db", otherLimeDatabase())

        let failed = await FailingMove.whileMoving(to: hotURL) { () -> Bool in
            do { try hotServer.replaceDatabaseFromSnapshot(snapshot); return false } catch { return true }
        }

        XCTAssertTrue(failed)
        XCTAssertEqual(try tableRows(hotURL), ["hot|熱|3"] + userTable)
        XCTAssertEqual(try wordsForKeys(hotServer), ["測試"], "the keyboard must still find the word")
    }

    // MARK: - A stop or a full disk between the restore and the keyboard

    /// LIME is stopped after the database is in place and before it is published.
    func testRestoreThatWasStoppedIsPublishedAtTheNextStart() throws {
        try useNoModel() // The first start publishes too.
        let hotServer = try makeHotCopy()
        // As in a backup of this app: its changes are marked. The tables alone do not show that they are new.
        let backup = try file("marked.db", otherLimeDatabase())
        try execute("""
            CREATE TABLE IF NOT EXISTS sync_meta (key TEXT PRIMARY KEY, value TEXT);
            DELETE FROM sync_meta;
            INSERT INTO sync_meta (key, value) VALUES ('editor_fence_protocol', '1');
            """, in: backup)
        try server.restoreDatabase(srcFilePath: zip("good.zip", [("lime.db", Data(contentsOf: backup))]).path)
        try engine(hotServer).scanAndApply(hasFullAccess: false)
        XCTAssertEqual(try tableRows(hotURL), userTable, "not published yet")

        // The same call as at the start of the app and before a backup.
        server = DBServer(_testDatabaseDirectory: coldDir)
        try server.publishPendingEditorChanges()
        try engine(hotServer).scanAndApply(hasFullAccess: false)

        XCTAssertEqual(try tableRows(hotURL), ["other|別|1"], "the keyboard must get the restored data")
        let generation = try SyncMetaStore(databaseURL: coldURL).generation()
        try server.publishPendingEditorChanges()
        XCTAssertEqual(try SyncMetaStore(databaseURL: coldURL).generation(), generation, "only once")
    }

    /// Only publishing fails. The message must not say that the old data is unchanged.
    func testRestoreThatCannotBePublishedSaysSoAndIsPublishedLater() async throws {
        let hotServer = try makeHotCopy()
        let backup = try zip("good.zip", [("lime.db", try otherLimeDatabase())])
        ColdPublisher.testHook = { if $0 == .isPublishing { throw DBServerError.writeFailed } }

        let result = await makeController().restoreDB(from: backup)
        XCTAssertEqual(try tableRows(coldURL), ["other|別|1"], "the restore itself worked")
        guard case .failure(LimeIME.DBServerError.restoredButNotPublished) = result else {
            return XCTFail("wrong message: \(result)")
        }

        ColdPublisher.testHook = nil
        try execute("INSERT INTO custom (code, word, score) VALUES ('later', '後', 2)", in: coldURL)
        try server.publishPendingEditorChanges()
        try engine(hotServer).scanAndApply(hasFullAccess: false)
        XCTAssertEqual(try tableRows(hotURL), ["later|後|2", "other|別|1"])
    }

    /// The tables of an Android backup can have more columns than those that this app has published.
    func testRestoreOfABackupWithOtherColumnsReachesTheKeyboard() async throws {
        let hotServer = try makeHotCopy()
        let other = try file("columns.db", otherLimeDatabase())
        try execute("ALTER TABLE custom ADD COLUMN related TEXT", in: other)
        let backup = try zip("columns.zip", [("databases/lime.db", Data(contentsOf: other))])

        let result = await makeController().restoreDB(from: backup)

        if case .failure(let error) = result { XCTFail("restore must work: \(error)") }
        try engine(hotServer).scanAndApply(hasFullAccess: false)
        XCTAssertEqual(try tableRows(hotURL), ["other|別|1"])
    }

    /// The keyboard writes learned words into the database of the app while it holds this lock.
    func testRestoreDoesNotReplaceTheDatabaseWhileTheKeyboardWrites() async throws {
        let backup = try zip("good.zip", [("lime.db", try otherLimeDatabase())])
        let lock = try LimeIME.KeyboardFlushLock.shared(baseURL: coldDir)
        XCTAssertTrue(try lock.lock(timeout: 1))
        let refused = await makeController().restoreDB(from: backup)
        try lock.unlock()

        guard case .failure(LimeIME.DBServerError.databaseBusy) = refused else {
            return XCTFail("the restore must say that the database is busy: \(refused)")
        }
        try assertUserDataComplete()
        if case .failure(let error) = await makeController().restoreDB(from: backup) { XCTFail("\(error)") }
        XCTAssertEqual(try tableRows(coldURL), ["other|別|1"])
    }

    // MARK: - After LIME 6.1.38 restored the database of another app

    /// 6.1.38 marked the database as restored. It could not publish it, because the user changed no setting of an
    /// input method after that. The keyboard still has everything.
    func testDatabaseOfAnotherAppFromAnOldRestoreIsSetAsideAndTheWordsComeBack() throws {
        for (number, isMarked) in [(1, true), (2, false)] {
            try useNoModelInOldLime()
            let hotServer = try makeHotCopy()
            try execute("INSERT INTO custom (code, word, score) VALUES ('hot', '熱', 3)", in: hotURL)
            let epoch = try SyncMetaStore(databaseURL: coldURL).epochUUID()
            try restoreForeignDatabaseAsOldLime(marked: isMarked)
            XCTAssertEqual(try tableRows(coldURL), [], "as in 6.1.38: an empty list")

            // As at the start of the app after the update.
            server = DBServer(_testDatabaseDirectory: coldDir)
            try server.publishPendingEditorChanges()
            try engine(hotServer).scanAndApply(hasFullAccess: false)

            try assertUserDataComplete()
            XCTAssertEqual(try tableRows(hotURL), ["hot|熱|3"] + userTable, "the keyboard must keep its words")
            XCTAssertEqual(try relatedRows(hotURL), userRelated)
            XCTAssertEqual(try SyncMetaStore(databaseURL: coldURL).epochUUID(), epoch)
            let kept = URL(fileURLWithPath: coldURL.path + ".foreign" + (number == 1 ? "" : "\(number)"))
            XCTAssertEqual(try strings("SELECT body FROM notes", in: kept), ["我的筆記"], "the other file stays")
            XCTAssertFalse(FileManager.default.fileExists(atPath: coldURL.path + ".foreign\(number + 1)"))

            // A change in the app reaches the keyboard again.
            _ = try server.performEditorMutation(.addMapping(table: "custom", code: "new", word: "新"))
            try server.publishPendingEditorChanges()
            try engine(hotServer).scanAndApply(hasFullAccess: false)
            XCTAssertTrue(try tableRows(hotURL).contains("new|新|0"))
            try execute("DELETE FROM custom WHERE code IN ('new', 'hot')", in: hotURL)
            try execute("DELETE FROM custom WHERE code = 'new'", in: coldURL)
        }
    }

    /// 6.1.38 could make a backup of such a database. It has the tables of LIME, but they are empty.
    func testBackupOfTheDatabaseOfAnotherAppIsRefusedAtOnce() async throws {
        _ = try makeHotCopy()
        let epoch = try SyncMetaStore(databaseURL: coldURL).epochUUID()
        let broken = try file("broken.db", database("notes.db", """
            CREATE TABLE notes (_id INTEGER PRIMARY KEY, body TEXT);
            INSERT INTO notes (body) VALUES ('我的筆記');
            """))
        try LimeDB(path: broken.path).closeForReplacement()
        _ = try SyncMetaStore(databaseURL: broken).replaceEpochUUID()
        try DatabaseFile.foldIntoOneFile(broken)

        try await assertRestoreRefused(zip("broken.zip", [("lime.db", Data(contentsOf: broken))]))

        XCTAssertEqual(try SyncMetaStore(databaseURL: coldURL).epochUUID(), epoch, "nothing was replaced")
        XCTAssertFalse(FileManager.default.fileExists(atPath: coldURL.path + ".foreign"))
    }

    /// The snapshot has other data here, so a database that is wrongly taken for a foreign one is seen at once.
    func testOldDatabaseOfLimeIsNeverSetAside() throws {
        let android = """
            CREATE TABLE android_metadata (locale TEXT);
            CREATE TABLE custom (_id INTEGER PRIMARY KEY, code TEXT, word TEXT, score INTEGER);
            CREATE TABLE related (_id INTEGER PRIMARY KEY, pword TEXT, cword TEXT, score INTEGER, user_score INTEGER);
            CREATE TABLE im (_id INTEGER PRIMARY KEY, code TEXT, title TEXT, desc TEXT, keyboard TEXT, disable BOOLEAN,
                             selkey TEXT, endkey TEXT, spacestyle TEXT);
            CREATE TABLE keyboard (_id INTEGER PRIMARY KEY, code TEXT, name TEXT, desc TEXT, type TEXT, image TEXT,
                imkb TEXT, imshiftkb TEXT, engkb TEXT, engshiftkb TEXT, symbolkb TEXT, symbolshiftkb TEXT,
                defaultkb TEXT, defaultshiftkb TEXT, extendedkb TEXT, extendedshiftkb TEXT, disable BOOLEAN);
            """
        // The first LIME for iOS had only this table in its file, and LimeDB made all others.
        let firstIOS = "CREATE TABLE related (_id INTEGER PRIMARY KEY AUTOINCREMENT, pword TEXT, cword TEXT,"
            + " base_score INTEGER DEFAULT 0, user_score INTEGER DEFAULT 0);"
        _ = try makeHotCopy()
        try leaveSnapshotOfLime6(coldURL)
        let bundled = try Data(contentsOf: XCTUnwrap(Bundle.main.url(forResource: "lime", withExtension: "db")))
        for (name, sql) in [("the file in the app", nil), ("android", android), ("first iOS", firstIOS), ("made by LimeDB", "")] {
            for version in [0, 77, 101, 102, 103, 104] {
                try server._datasourceForTesting?.closeForReplacement()
                discardLive()
                if let sql {
                    try database("lime-\(UUID().uuidString).db", sql + "PRAGMA user_version = \(version)").write(to: coldURL)
                } else {
                    try bundled.write(to: coldURL)
                    if version > 0 { try execute("PRAGMA user_version = \(version)", in: coldURL) }
                }
                try LimeDB(path: coldURL.path).closeForReplacement()
                try execute("INSERT INTO custom (code, word, score) VALUES ('old', '舊', 1)", in: coldURL)
                _ = try SyncMetaStore(databaseURL: coldURL).replaceEpochUUID()

                server = DBServer(_testDatabaseDirectory: coldDir)
                XCTAssertNotNil(server._datasourceForTesting)

                XCTAssertEqual(try tableRows(coldURL), ["old|舊|1"], "\(name) \(version)")
                XCTAssertFalse(FileManager.default.fileExists(atPath: coldURL.path + ".foreign"), "\(name) \(version)")
            }
        }
    }

    /// While the keyboard writes, LIME must neither replace the file nor publish the empty tables.
    func testDatabaseOfAnotherAppWaitsForTheKeyboard() throws {
        try useNoModelInOldLime()
        let hotServer = try makeHotCopy()
        try restoreForeignDatabaseAsOldLime(marked: true)
        let lock = try LimeIME.KeyboardFlushLock.shared(baseURL: coldDir)
        XCTAssertTrue(try lock.lock(timeout: 1))
        server = DBServer(_testDatabaseDirectory: coldDir)
        XCTAssertThrowsError(try server.publishPendingEditorChanges())
        try lock.unlock()
        try engine(hotServer).scanAndApply(hasFullAccess: false)
        XCTAssertEqual(try tableRows(hotURL), userTable)

        try server.publishPendingEditorChanges()
        try assertUserDataComplete()
    }

    func testFullStorageKeepsEverythingAndTheWordsComeBackLater() async throws {
        try useNoModel()
        let hotServer = try makeHotCopy()
        try restoreForeignDatabaseAsOldLime(marked: true)
        for _ in 1...2 {
            server = DBServer(_testDatabaseDirectory: coldDir)
            let failed = await FailingMove.whileMoving(to: coldURL) { () -> Bool in
                do { try self.server.publishPendingEditorChanges(); return false } catch { return true }
            }
            XCTAssertTrue(failed)
            try engine(hotServer).scanAndApply(hasFullAccess: false)
            XCTAssertEqual(try tableRows(hotURL), userTable)
            XCTAssertEqual(try strings("SELECT body FROM notes", in: coldURL), ["我的筆記"])
        }

        try server.publishPendingEditorChanges()
        try assertUserDataComplete()
        try assertKeptFiles(1)
    }

    /// LIME was stopped when the other file already had its second name.
    func testStopAfterTheSecondNameMakesNoOtherOne() throws {
        try useNoModelInOldLime()
        let hotServer = try makeHotCopy()
        try restoreForeignDatabaseAsOldLime(marked: true)
        try FileManager.default.linkItem(atPath: coldURL.path, toPath: coldURL.path + ".foreign")

        server = DBServer(_testDatabaseDirectory: coldDir)
        try server.publishPendingEditorChanges()
        try engine(hotServer).scanAndApply(hasFullAccess: false)

        try assertUserDataComplete()
        XCTAssertEqual(try tableRows(hotURL), userTable)
        try assertKeptFiles(1)
    }

    /// It never reached the keyboard. It is not lost, and the message asks for it again.
    func testInputMethodInstalledAfterTheWrongRestoreStaysInTheKeptFile() throws {
        try useNoModelInOldLime()
        let hotServer = try makeHotCopy()
        try restoreForeignDatabaseAsOldLime(marked: true)
        try execute("""
            CREATE TABLE IF NOT EXISTS array (_id INTEGER PRIMARY KEY, code TEXT, word TEXT, score INTEGER, basescore INTEGER);
            INSERT INTO array (code, word, score) VALUES ('a', '列', 1);
            INSERT INTO im (code, title, desc) VALUES ('array', 'name', '行列');
            INSERT INTO custom (code, word, score) VALUES ('later', '後', 2);
            """, in: coldURL)

        server = DBServer(_testDatabaseDirectory: coldDir)
        try server.publishPendingEditorChanges()
        try engine(hotServer).scanAndApply(hasFullAccess: false)

        try assertUserDataComplete()
        XCTAssertEqual(try tableRows(hotURL), userTable)
        let kept = URL(fileURLWithPath: coldURL.path + ".foreign")
        XCTAssertEqual(try strings("SELECT word FROM array UNION ALL SELECT word FROM custom", in: kept), ["列", "後"])
    }

    /// iOS does not have every module for text search. SQLite then cannot even tell the columns of the table.
    func testDatabaseOfAnotherAppWithAnUnknownModuleDoesNotKeepLimeClosed() throws {
        try useNoModelInOldLime()
        let hotServer = try makeHotCopy()
        var foreign = try database("module.db", "CREATE VIRTUAL TABLE notes USING fts4(body); INSERT INTO notes VALUES ('x')")
        let module = try XCTUnwrap(foreign.range(of: Data("USING fts4".utf8)))
        foreign.replaceSubrange(module, with: Data("USING ftsX".utf8))
        try restoreForeignDatabaseAsOldLime(marked: true, foreign)

        server = DBServer(_testDatabaseDirectory: coldDir)
        XCTAssertNotNil(server._datasourceForTesting)
        try server.publishPendingEditorChanges()
        try engine(hotServer).scanAndApply(hasFullAccess: false)

        try assertUserDataComplete()
        XCTAssertEqual(try tableRows(hotURL), userTable)
        try assertKeptFiles(1)
    }

    /// There is nothing to put back, but the keyboard still has the words. A restore must work while the pages
    /// of the app try to open the database.
    func testDamagedSnapshotIsNotReplacedByTheEmptyTablesUntilTheUserRestores() throws {
        let backup = try zip("good.zip", [("lime.db", try otherLimeDatabase())])
        let snapshot = SyncPaths.oldSnapshot(coldDir)
        for isUnreadable in [false, true] {
            try useNoModelInOldLime()
            let hotServer = try makeHotCopy()
            try restoreForeignDatabaseAsOldLime(marked: true)
            if isUnreadable {
                try noise(20_000).write(to: snapshot)
            } else {
                try execute("DROP TABLE related", in: snapshot)
            }
            server = DBServer(_testDatabaseDirectory: coldDir)
            XCTAssertThrowsError(try server.publishPendingEditorChanges())
            if !isUnreadable { try engine(hotServer).scanAndApply(hasFullAccess: false) }
            XCTAssertEqual(try tableRows(hotURL), userTable, "the keyboard must keep its words")
            XCTAssertEqual(try strings("SELECT body FROM notes", in: coldURL), ["我的筆記"])

            let stop = DispatchSemaphore(value: 0), stopped = DispatchSemaphore(value: 0)
            let app = server!
            DispatchQueue.global().async {
                while stop.wait(timeout: .now() + 0.001) == .timedOut { _ = app._datasourceForTesting }
                stopped.signal()
            }
            let result = Result { try server.restoreDatabase(srcFilePath: backup.path) }
            stop.signal()
            stopped.wait()

            XCTAssertNoThrow(try result.get())
            XCTAssertEqual(try tableRows(coldURL), ["other|別|1"], "never an empty database")
            try server.publishPendingEditorChanges()
            try engine(hotServer).scanAndApply(hasFullAccess: false)
            XCTAssertEqual(try tableRows(hotURL), ["other|別|1"])

            // The user data again, for the next round. In LIME there is only one server for a file, so the first start of this one must end before.
            let end = Date().addingTimeInterval(60)
            while SuppliedDatabase.hasModel, Date() < end, try !server.runFirstStart(),
                  try DatabaseQueue(path: coldURL.path).read(FirstStart.isNeeded) { Thread.sleep(forTimeInterval: 0.1) }
            try server._datasourceForTesting?.closeForReplacement()
            discardLive()
            server = DBServer(_testDatasource: try LimeDB(path: coldURL.path))
            try addUserData(to: coldURL)
        }
    }

    // MARK: - Needs names that dce97a54 does not have

    /// SQLite makes a new and empty database if the file is gone.
    func testRestoreFailsIfItsFileIsGone() throws {
        let gone = coldDir.appendingPathComponent("lime.db.restore_tmp")
        XCTAssertThrowsError(try server.installRestoredDatabase(gone))
        XCTAssertFalse(FileManager.default.fileExists(atPath: gone.path))
        try assertUserDataComplete()
    }

    func testUserSeesOnceThatTheOldDataIsBack() throws {
        try useNoModelInOldLime()
        _ = try makeHotCopy()
        XCTAssertNil(server.foreignRestoreNotice())
        try restoreForeignDatabaseAsOldLime(marked: true)
        for _ in 1...2 { // Also at the next start, until the user has seen it.
            server = DBServer(_testDatabaseDirectory: coldDir)
            XCTAssertNotNil(server.foreignRestoreNotice())
            XCTAssertNil(server.openProblem())
        }
        server.clearForeignRestoreNotice()
        server = DBServer(_testDatabaseDirectory: coldDir)
        XCTAssertNil(server.foreignRestoreNotice())
    }

    func testUserSeesWhyTheDatabaseIsClosed() async throws {
        try useNoModelInOldLime()
        _ = try makeHotCopy()
        try restoreForeignDatabaseAsOldLime(marked: true)
        server = DBServer(_testDatabaseDirectory: coldDir)

        await FailingMove.whileMoving(to: coldURL) {
            XCTAssertEqual(self.server.openProblem(), LimeIME.DBServerError.repairNeedsSpace.localizedDescription)
            XCTAssertNil(self.server.foreignRestoreNotice(), "the old data is not back yet")
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: LimeIME.DatabaseFile.foreignRestoreNotice(coldDir).path),
                      "the notice comes before the last step")

        let lock = try LimeIME.KeyboardFlushLock.shared(baseURL: coldDir)
        XCTAssertTrue(try lock.lock(timeout: 1))
        XCTAssertEqual(server.openProblem(), LimeIME.DBServerError.repairNeedsTime.localizedDescription)
        try lock.unlock()

        let snapshot = SyncPaths.oldSnapshot(coldDir), good = try Data(contentsOf: snapshot)
        try noise(20_000).write(to: snapshot)
        XCTAssertEqual(server.openProblem(), LimeIME.DBServerError.repairNeedsBackup.localizedDescription)
        try good.write(to: snapshot)

        XCTAssertNil(server.openProblem())
        XCTAssertNotNil(server.foreignRestoreNotice())
        // After a restore, the message would be wrong.
        try server.restoreDatabase(srcFilePath: zip("good.zip", [("lime.db", try otherLimeDatabase())]).path)
        XCTAssertNil(server.foreignRestoreNotice())
    }

    // MARK: - Helpers for a database of another app

    private func assertKeptFiles(_ count: Int, line: UInt = #line) throws {
        let files = try FileManager.default.contentsOfDirectory(atPath: coldDir.path).filter { $0.contains(".foreign") }
        XCTAssertEqual(files.count, count, "\(files)", line: line)
    }

    /// What 6.1.38 did: it put the file in place, LimeDB made the missing tables, and only publishing failed.
    /// Old LIME is another app: nothing of this process may still work in its file. A test calls `useNoModel` before it, so that no first start
    /// runs in the background, and this brings the model back for the new LIME.
    private func restoreForeignDatabaseAsOldLime(marked: Bool, _ foreign: Data? = nil) throws {
        XCTAssertFalse(SuppliedDatabase.hasModel)
        defer { SuppliedDatabase.url = modelAfterOldLime }
        try leaveSnapshotOfLime6(coldURL)
        try server._datasourceForTesting?.closeForReplacement()
        discardLive()
        try (foreign ?? database("foreign-\(UUID().uuidString).db", """
            CREATE TABLE notes (_id INTEGER PRIMARY KEY, body TEXT);
            INSERT INTO notes (body) VALUES ('我的筆記');
            """)).write(to: coldURL)
        try LimeDB(path: coldURL.path).closeForReplacement()
        if marked { _ = try SyncMetaStore(databaseURL: coldURL).replaceEpochUUID() }
    }

    private func discardLive() {
        for suffix in ["", "-wal", "-shm", "-journal"] {
            try? FileManager.default.removeItem(atPath: coldURL.path + suffix)
        }
    }

    // MARK: - Import: faults 5 and 6

    func testImportOfGoodTableReplacesTheTable() throws {
        try importDatabaseFile(server: server, url: zip("good.limedb", [("custom.db", try mappingDatabase())]),
                               tableName: "custom")
        XCTAssertEqual(try tableRows(coldURL), ["abc|新|0"])
        XCTAssertEqual(try relatedRows(coldURL), userRelated)
    }

    func testFault5RefusedImportKeepsTheOldTable() throws {
        let foreign = try database("foreign.db", "CREATE TABLE notes (_id INTEGER PRIMARY KEY, body TEXT)")
        let damaged = try zip("damaged.limedb", [("custom.db", try mappingDatabase())])
        try flipByteInFirstEntry(of: damaged, entry: "custom.db", offset: 5_000)
        for source in [try zip("foreign.limedb", [("custom.db", foreign)]),
                       try zip("noise.limedb", [("custom.db", noise(20_000))]),
                       damaged] {
            XCTAssertThrowsError(try importDatabaseFile(server: server, url: source, tableName: "custom"),
                                 source.lastPathComponent)
            try assertUserDataComplete()
        }
    }

    /// Such a table loses a few words without any error. Only the check of the whole file sees it.
    func testFault5DamagedTableThatStillHasWordsIsRefused() throws {
        var data = try database("cells.db", """
            CREATE TABLE custom (_id INTEGER PRIMARY KEY AUTOINCREMENT, code TEXT, word TEXT, score INTEGER, basescore INTEGER);
            WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 3000)
            INSERT INTO custom (code, word) SELECT 'a' || i, '字' || i FROM n;
            """)
        let pageSize = Int(data[16]) << 8 | Int(data[17])
        let count = { (page: Int) in Int(data[page + 3]) << 8 | Int(data[page + 4]) }
        let page = try XCTUnwrap(Array(stride(from: pageSize, to: data.count, by: pageSize))
            .last { data[$0] == 13 && count($0) > 50 })
        let fewer = count(page) - 5
        data[page + 3] = UInt8(fewer >> 8)
        data[page + 4] = UInt8(fewer & 255)
        XCTAssertEqual(try strings("SELECT count(*) FROM custom", in: file("read.db", data)), ["2995"])

        XCTAssertThrowsError(try importDatabaseFile(server: server, url: zip("cells.limedb", [("custom.db", data)]),
                                                    tableName: "custom"))
        try assertUserDataComplete()
    }

    func testFault5TextWithoutWordsKeepsTheOldTable() throws {
        for (name, content) in [("empty.cin", Data()), ("noise.cin", Data(count: 4_000))] {
            XCTAssertThrowsError(try server.importTxtFile(at: file(name, content).path, tableName: "custom",
                                                          progress: nil), name)
            try assertUserDataComplete()
        }
    }

    // A text of another encoding: the reader ends at the first line that is not UTF-8, like at the end of the file.

    private let cinText = "%cname 好\n%chardef begin\nabc 木\nabd 舊\n%chardef end\n"
    /// In UTF-16, 木 has the bytes of two ASCII characters.
    private let limeText = "abc|木\nabd|舊\n"

    func testEncodingUTF16WithBOMKeepsTheOldTable() async throws {
        for (name, text) in [("other.cin", cinText), ("other.lime", limeText)] {
            for encoding in [String.Encoding.utf16LittleEndian, .utf16BigEndian] {
                try await assertNotUTF8(name, XCTUnwrap(("\u{FEFF}" + text).data(using: encoding)), at: 1)
            }
        }
    }

    func testEncodingUTF16WithoutBOMKeepsTheOldTable() async throws {
        for (name, text) in [("other.cin", cinText), ("other.lime", limeText)] {
            for encoding in [String.Encoding.utf16LittleEndian, .utf16BigEndian] {
                try await assertNotUTF8(name, XCTUnwrap(text.data(using: encoding)), at: 1)
            }
        }
    }

    func testEncodingBig5KeepsTheOldTable() async throws {
        let big5 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.big5.rawValue)))
        try await assertNotUTF8("other.cin", XCTUnwrap(cinText.data(using: big5)), at: 1)
        try await assertNotUTF8("other.lime", XCTUnwrap(limeText.data(using: big5)), at: 1)
        // The first word is valid UTF-8 by chance.
        try await assertNotUTF8("other.cin", bytes("%chardef begin\nabc \u{C4}\u{A3}\nabd \u{B7}\u{73}\n%chardef end\n"), at: 3)
        try await assertNotUTF8("other.lime", bytes("abc|\u{C4}\u{A3}\nabd|\u{B7}\u{73}\n"), at: 2)
    }

    func testEncodingOneWrongLineKeepsTheOldTable() async throws {
        try await assertNotUTF8("other.cin", bytes("%chardef begin\nabc a\nabd \u{A4}\u{EB}\nabe b\n%chardef end\n"), at: 3)
        try await assertNotUTF8("other.lime", bytes("abc|a\nabd|\u{A4}\u{EB}\nabe|b\n"), at: 2)
        // The last line has no end, and its last character is not complete.
        try await assertNotUTF8("other.lime", bytes("abc|a\nabd|\u{E6}\u{9C}"), at: 2)
    }

    func testEncodingWrongByteInCommentKeepsTheOldTable() async throws {
        try await assertNotUTF8("other.cin", bytes("%chardef begin\nabc a\n# \u{B5}\u{F9}\nabd b\n%chardef end\n"), at: 3)
        try await assertNotUTF8("other.lime", bytes("abc|a\n# \u{B5}\u{F9}\nabd|b\n"), at: 2)
    }

    func testEncodingNULKeepsTheOldTable() async throws {
        try await assertNotUTF8("other.cin", bytes("%chardef begin\nabc a\nabd b\0\n%chardef end\n"), at: 3)
        try await assertNotUTF8("other.lime", bytes("abc|a\nabd|b\0\n"), at: 2)
    }

    func testEncodingUTF8WithBOMIsImported() async throws {
        // The tag in the first line counts too.
        let files = [("name.cin", cinText, "好"), ("begin.cin", "%chardef begin\nabc 木\nabd 舊\n%chardef end\n", nil),
                     ("name.lime", "@cname@|好\n" + limeText, "好"), ("words.lime", limeText, nil)]
        for (name, text, title) in files {
            let source = try file(name, Data(("\u{FEFF}" + text).utf8))
            let result = await makeController().importTxtFile(url: source, tableName: "custom")

            if case .failure(let error) = result { XCTFail("\(name): \(error)") }
            XCTAssertEqual(try tableRows(coldURL), ["abc|木|0", "abd|舊|0"], name)
            if let title {
                XCTAssertEqual(try strings("SELECT desc FROM im WHERE code = 'custom' AND title = 'name'", in: coldURL), [title], name)
            }
        }
    }

    /// Emoji and other characters above U+FFFF, also joined ones, come back from an export of LIME.
    func testEncodingExportOfLimeIsImported() async throws {
        let special = ["😀", "👨‍👩‍👧", "𠮷", "a|b"]
        for word in special { try execute("INSERT INTO custom (code, word, score, basescore) VALUES ('zzr', '\(word)', 1, 0)", in: coldURL) }
        let before = try tableRows(coldURL)
        XCTAssertEqual(before.count, special.count + 1)
        let export = root.appendingPathComponent("export.lime")
        XCTAssertTrue(server.exportTxtTable(table: "custom", targetFile: export, imConfigList: nil))
        try execute("DELETE FROM custom", in: coldURL)

        let result = await makeController().importTxtFile(url: export, tableName: "custom")

        if case .failure(let error) = result { XCTFail("the import must work: \(error)") }
        XCTAssertEqual(try tableRows(coldURL), before)
    }

    private func assertNotUTF8(_ name: String, _ content: Data, at number: Int, line: UInt = #line) async throws {
        let source = try file(name, content)
        for keepLearned in [false, true] {
            let result = await makeController().importTxtFile(url: source, tableName: "custom", restoreLearning: keepLearned)

            try assertUserDataComplete(line: line)
            if case .failure(let error) = result {
                XCTAssertEqual(error.localizedDescription, "檔案不是 UTF-8 編碼（第 \(number) 行）。原有資料沒有變更。", name, line: line)
            } else {
                XCTFail("\(name): the user must see an error", line: line)
            }
        }
    }

    /// One byte for each character
    private func bytes(_ content: String) throws -> Data {
        try XCTUnwrap(content.data(using: .isoLatin1))
    }

    func testFault6ZipWithSeveralDatabasesIsRefused() throws {
        let several = try zip("several.limedb", [("first.db", try mappingDatabase()),
                                                 ("second.db", try mappingDatabase())])
        let backup = try zip("backup.zip", [("lime.db", try otherLimeDatabase()), ("shared_prefs.bak", Data("x".utf8))])
        for source in [several, backup] {
            XCTAssertThrowsError(try importDatabaseFile(server: server, url: source, tableName: "custom"))
            try assertUserDataComplete()
            XCTAssertThrowsError(try server.importFromZip(at: source, tableName: "custom"))
            try assertUserDataComplete()
        }
    }

    // MARK: - Backup: faults 7 and 12

    /// The keyboard answers a backup request. It must first take over what the app has published.
    func testFault7BackupRightAfterRestoreHasTheRestoredData() throws {
        let hotServer = try makeHotCopy()
        try execute("DELETE FROM custom; INSERT INTO custom (code, word, score) VALUES ('new', '還', 5)",
                    in: coldURL)
        _ = try SyncMetaStore(databaseURL: coldURL).replaceEpochUUID()
        try server.publishColdSnapshot()
        try requestBackup()

        try engine(hotServer).scanAndApply()

        XCTAssertEqual(try tableRows(SyncPaths.backupSnapshot(coldDir)), ["new|還|5"])
    }

    /// An old backup must not look like a complete one.
    func testFault7NoBackupIfTheKeyboardCannotApplyTheChanges() throws {
        let hotServer = try makeHotCopy()
        // The keyboard cannot read what the app has published.
        try server._datasourceForTesting?.closeForReplacement()
        for suffix in ["-wal", "-shm"] {
            let sidecar = URL(fileURLWithPath: SyncPaths.coldDB(coldDir).path + suffix)
            if FileManager.default.fileExists(atPath: sidecar.path) {
                try FileManager.default.removeItem(at: sidecar)
            }
        }
        try noise(20_000).write(to: SyncPaths.coldDB(coldDir))
        try requestBackup()

        XCTAssertThrowsError(try engine(hotServer).scanAndApply())

        XCTAssertFalse(FileManager.default.fileExists(atPath: SyncPaths.backupSnapshot(coldDir).path),
                       "there must be no old backup")
        let receipt = try JSONDecoder().decode(ExportReceipt.self, from: Data(contentsOf: SyncPaths.receipt(coldDir)))
        XCTAssertEqual(receipt.failed, true, "the app must not wait and then give wrong advice")
        XCTAssertEqual(try tableRows(hotURL), userTable, "the keyboard keeps its data")
    }

    func testFault7TheAppSaysThatTheKeyboardCouldNotMakeTheBackup() async throws {
        let base = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: LIMEPreferenceManager.suiteName)
            ?? FileManager.default.temporaryDirectory
        let keyboard = Task.detached { try await Self.answerBackupRequest(in: base, with: nil) }

        let result = await makeController().backupDBAsync()

        try await keyboard.value
        guard case .failure(let error) = result else { return XCTFail("there must be no backup") }
        XCTAssertEqual(error.localizedDescription, "鍵盤無法套用最新資料，請稍後再試")
    }

    /// Otherwise the keyboard makes a backup without the last changes in the editor.
    func testFault7TheAppPublishesItsChangesBeforeABackup() async throws {
        _ = try makeHotCopy()
        _ = try server.performEditorMutation(.addMapping(table: "custom", code: "edit", word: "改"))
        XCTAssertFalse(try isPublished(coldURL), "not published yet")
        let base = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: LIMEPreferenceManager.suiteName)
            ?? FileManager.default.temporaryDirectory
        let keyboard = Task.detached { try await Self.answerBackupRequest(in: base, with: nil) }

        _ = await makeController().backupDBAsync()

        try await keyboard.value
        XCTAssertTrue(try isPublished(coldURL))
        XCTAssertEqual(try tableRows(coldURL), ["edit|改|0"] + userTable)
    }

    func testKeyboardWithoutFullAccessMakesNoBackup() throws {
        let hotServer = try makeHotCopy()
        try requestBackup()

        try engine(hotServer).scanAndApply(hasFullAccess: false)

        XCTAssertFalse(FileManager.default.fileExists(atPath: SyncPaths.backupSnapshot(coldDir).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: SyncPaths.receipt(coldDir).path))
    }

    /// The app owns the list of input methods. The copy in the keyboard is old.
    /// This test plays the keyboard: it answers the request with a database without that list.
    func testFault12BackupHasTheInputMethodsOfTheApp() async throws {
        let keyboardData = try database("keyboard.db", """
            CREATE TABLE im (_id INTEGER PRIMARY KEY AUTOINCREMENT, code TEXT, title TEXT, desc TEXT,
                             keyboard TEXT, disable BOOLEAN, selkey TEXT, endkey TEXT, spacestyle TEXT);
            CREATE TABLE related (_id INTEGER PRIMARY KEY, pword TEXT, cword TEXT, basescore INTEGER, score INTEGER);
            CREATE TABLE custom (_id INTEGER PRIMARY KEY, code TEXT, word TEXT, score INTEGER, basescore INTEGER);
            INSERT INTO custom (code, word, score) VALUES ('zzq', '測試', 7);
            INSERT INTO im (code, title, desc) VALUES ('custom', 'name', '舊的名稱');
            """)
        let base = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: LIMEPreferenceManager.suiteName)
            ?? FileManager.default.temporaryDirectory
        let keyboard = Task.detached { try await Self.answerBackupRequest(in: base, with: keyboardData) }

        let result = await makeController().backupDBAsync()

        try await keyboard.value
        let backup = try result.get()
        defer { try? FileManager.default.removeItem(at: backup) }
        let restored = root.appendingPathComponent("from-backup.db")
        let archive = try Archive(url: backup, accessMode: .read)
        _ = try archive.extract(try XCTUnwrap(archive["lime.db"]), to: restored)
        XCTAssertEqual(try tableRows(restored), userTable, "the words come from the keyboard")
        XCTAssertEqual(try strings("SELECT desc FROM im WHERE code = 'custom' AND title = 'name'", in: restored),
                       ["我的輸入法"], "the list of input methods comes from the app")
    }

    // MARK: - Temporary copies

    func testNoCopyStaysAfterAFailedPublish() throws {
        let files = { try FileManager.default.contentsOfDirectory(atPath: self.coldDir.path).filter { $0.hasPrefix(".cold.") } }
        try server.publishColdSnapshot()
        try execute("INSERT INTO custom (code, word) SELECT 'x', hex(randomblob(500000))", in: coldURL)
        var failed = false
        try withFileSizeLimit(512 * 1024) {
            do { try server.publishColdSnapshot() } catch { failed = true }
        }
        XCTAssertTrue(failed)
        XCTAssertEqual(try files(), [])
    }

    func testCopiesOfAStoppedLimeAreDeletedAtTheNextStart() throws {
        let temporary = root.appendingPathComponent("tmp", isDirectory: true)
        let outbox = SyncPaths.outboxDir(coldDir)
        for dir in [temporary, outbox, coldDir.appendingPathComponent("preferences")] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let app = [".cold.1.limedb.tmp", ".cold.1.limedb.tmp-journal", "lime.db.restore_tmp", "lime.db.restore_tmp-wal",
                   "lime.db.default_tmp", "shared_prefs.bak", "preferences/lime_prefs.json"]
            .map { coldDir.appendingPathComponent($0) }
            + ["lime_restore_1", "lime-import-1", "backup.zip_restore_1.zip"].map { temporary.appendingPathComponent($0) }
        let keyboard = [".hot-rebuild.1.limedb.tmp", "lime.db.sync_tmp", "lime.db.default_tmp-wal"]
            .map { hotDir.appendingPathComponent($0) } + [outbox.appendingPathComponent(".backup.1.limedb.tmp")]
        let others = [coldDir.appendingPathComponent("lime.db.damaged"), hotDir.appendingPathComponent("lime.db.damaged"),
                      temporary.appendingPathComponent("mine.zip"), outbox.appendingPathComponent("backup.limedb")]
        for url in app + keyboard + others { try Data("x".utf8).write(to: url) }
        let exists = { (url: URL) in FileManager.default.fileExists(atPath: url.path) }

        LimeIME.DatabaseFile.deleteOldCopiesOfApp(appGroup: coldDir, temporary: temporary)
        XCTAssertEqual(app.filter(exists), [])
        XCTAssertEqual(keyboard.filter(exists), keyboard)

        // The other keyboard may be working on a new one. A copy has the date of its source, which can be old.
        let source = try file("source.db", Data("x".utf8))
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: source.path)
        for url in keyboard {
            try FileManager.default.removeItem(at: url)
            try FileManager.default.copyItem(at: source, to: url)
            let date = try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
            XCTAssertLessThan(try XCTUnwrap(date).timeIntervalSinceNow, -3000, "the copy must look old")
        }
        LimeIME.DatabaseFile.deleteOldCopiesOfKeyboard(hot: hotDir, appGroup: coldDir)
        XCTAssertEqual(keyboard.filter(exists), keyboard)
        LimeIME.DatabaseFile.deleteOldCopiesOfKeyboard(hot: hotDir, appGroup: coldDir, now: Date(timeIntervalSinceNow: 3600))
        XCTAssertEqual(keyboard.filter(exists), [])
        XCTAssertEqual(others.filter(exists), others)
        try assertUserDataComplete()
    }

    // MARK: - Two controllers of the keyboard take over a restore at the same time

    /// The keyboard of the other app and the one that LIME opens after a restore are two controllers of one process.
    func testTwoTakeoversAtTheSameTime() throws {
        try execute("""
            INSERT INTO custom (code, word, score)
            WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 50000)
            SELECT 'many' || i, '多', 0 FROM n
            """, in: coldURL)
        _ = try SyncMetaStore(databaseURL: coldURL).replaceEpochUUID()
        try server.publishColdSnapshot()
        let hotServer = DBServer(_testDatabaseDirectory: hotDir, tracksHotLearning: true)
        try engine(hotServer).scanAndApply(hasFullAccess: false)

        var errors: [String] = [], twice = 0, inOldFile = 0
        for round in 0..<60 {
            _ = try SyncMetaStore(databaseURL: coldURL).replaceEpochUUID()
            try server.publishColdSnapshot()
            let result = NSLock()
            var applied = 0
            DispatchQueue.concurrentPerform(iterations: 2) { second in
                // The second one comes a little later in each round, so that it meets every step of the first.
                usleep(useconds_t(second * round * 1000))
                let one = Result { try self.engine(hotServer).scanAndApply(hasFullAccess: false) }
                result.lock()
                defer { result.unlock() }
                switch one {
                case .success(let changed): applied += changed ? 1 : 0
                case .failure(let error): errors.append("round \(round): \(error)")
                }
            }
            if applied > 1 { twice += 1 }
            // The user picks a word now.
            try XCTUnwrap(hotServer._datasourceForTesting).addOrUpdateMappingRecord("custom", "pick\(round)", "新", 1)
            do {
                if try strings("SELECT word FROM custom WHERE code = 'pick\(round)'", in: hotURL).isEmpty { inOldFile += 1 }
            } catch {
                errors.append("round \(round), read: \(error)")
            }
        }

        XCTAssertEqual(errors, [], "\(errors.count) takeovers failed")
        XCTAssertEqual(twice, 0, "the second takeover removes what was learned after the first")
        XCTAssertEqual(inOldFile, 0, "the open file must be the present file")
        let left = try FileManager.default.contentsOfDirectory(atPath: hotDir.path).filter { $0.contains("_tmp") }
        XCTAssertEqual(left, [])
    }

    /// The second controller has nothing to take over, but it still has the old list of input methods.
    func testEveryControllerSeesATakeoverOfAnotherOne() throws {
        let hotServer = try makeHotCopy()
        let before = hotServer.contentNumber
        XCTAssertFalse(try engine(hotServer).scanAndApply(hasFullAccess: false))
        hotServer.reopenIfReplaced()
        XCTAssertEqual(hotServer.contentNumber, before, "nothing changed")

        _ = try SyncMetaStore(databaseURL: coldURL).replaceEpochUUID()
        try server.publishColdSnapshot()
        XCTAssertTrue(try engine(hotServer).scanAndApply(hasFullAccess: false))
        let restored = hotServer.contentNumber
        XCTAssertGreaterThan(restored, before)

        try server.markTableChangedAndPublish("custom")
        XCTAssertTrue(try engine(hotServer).scanAndApply(hasFullAccess: false))
        XCTAssertGreaterThan(hotServer.contentNumber, restored)
    }

    // MARK: - The database of the keyboard is damaged or busy

    func testBusyKeyboardDatabaseIsNotReplaced() throws {
        let hotServer = try makeHotCopy()
        // Learned by the keyboard only. A new copy from the app would not have it.
        try execute("INSERT INTO custom (code, word, score) VALUES ('hot', '熱', 3)", in: hotURL)
        try requestBackup()
        try hotServer._datasourceForTesting?.closeForReplacement()
        let other = try DatabaseQueue(path: hotURL.path)
        try other.writeWithoutTransaction { db in
            // Nobody else can read now.
            _ = try String.fetchOne(db, sql: "PRAGMA journal_mode = DELETE")
            try db.execute(sql: "BEGIN EXCLUSIVE")
            XCTAssertThrowsError(try engine(hotServer).scanAndApply())
            try db.execute(sql: "COMMIT")
        }
        try other.close()

        XCTAssertEqual(try tableRows(hotURL), ["hot|熱|3"] + userTable)
        XCTAssertFalse(FileManager.default.fileExists(atPath: SyncPaths.backupSnapshot(coldDir).path))
        let receipt = try JSONDecoder().decode(ExportReceipt.self, from: Data(contentsOf: SyncPaths.receipt(coldDir)))
        XCTAssertEqual(receipt.failed, true, "the app must hear at once that there is no backup")
    }

    func testDamagedKeyboardDatabaseIsKeptAndReplaced() throws {
        let hotServer = try makeHotCopy()
        let kept = URL(fileURLWithPath: hotURL.path + ".damaged")
        var first: Data?
        for size in [20_000, 30_000] {
            try hotServer._datasourceForTesting?.closeForReplacement()
            for suffix in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: hotURL.path + suffix) }
            let damaged = noise(size)
            try damaged.write(to: hotURL)
            first = first ?? damaged

            XCTAssertTrue(try engine(hotServer).scanAndApply())

            XCTAssertEqual(try tableRows(hotURL), userTable, "the keyboard gets the words of the app")
            XCTAssertEqual(try Data(contentsOf: kept), first, "the first damaged file stays")
            XCTAssertEqual(try wordsForKeys(hotServer), ["測試"], "the keyboard uses the new file")
        }
    }

    func testDamagedKeyboardDatabaseStaysIfTheMoveFails() async throws {
        let hotServer = try makeHotCopy()
        try hotServer._datasourceForTesting?.closeForReplacement()
        for suffix in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: hotURL.path + suffix) }
        let damaged = noise(20_000)
        try damaged.write(to: hotURL)

        let failed = await FailingMove.whileMoving(to: hotURL) { () -> Bool in
            do { try self.engine(hotServer).scanAndApply(); return false } catch { return true }
        }

        XCTAssertTrue(failed)
        XCTAssertEqual(try Data(contentsOf: hotURL), damaged)
    }

    // MARK: - Related words: faults 8, 13 and 14

    /// The button in the app gives the chosen file, which is a ZIP, to `importDbRelated`.
    func testFault13ImportOfRelatedReachesAppAndKeyboard() throws {
        let hotServer = try makeHotCopy()
        let source = try zip("related.limedb", [("related.db", try relatedDatabase(
            columns: "score INTEGER, basescore INTEGER",
            "INSERT INTO related (pword, cword, score, basescore) VALUES ('甲', '乙', 5, 100)"))])

        try server.importDbRelated(sourcedb: source)

        XCTAssertEqual(try strings("SELECT score || '|' || basescore FROM related WHERE pword = '甲'", in: coldURL),
                       ["5|100"])
        try engine(hotServer).scanAndApply(hasFullAccess: false)
        XCTAssertEqual(try strings("SELECT score || '|' || basescore FROM related WHERE pword = '甲'", in: hotURL),
                       ["5|100"], "the keyboard must get the imported pairs as well")
    }

    /// The database that comes with the iOS app names the columns base_score and user_score.
    func testFault13ImportAcceptsTheColumnNamesOfTheBundledDatabase() throws {
        let source = try file("bundled.db", relatedDatabase(
            columns: "base_score INTEGER, user_score INTEGER",
            "INSERT INTO related (pword, cword, user_score, base_score) VALUES ('甲', '乙', 5, 100)"))

        try server.importDbRelated(sourcedb: source)

        XCTAssertEqual(try strings("SELECT score || '|' || basescore FROM related WHERE pword = '甲'", in: coldURL),
                       ["5|100"])
    }

    func testFault5RefusedImportOfRelatedKeepsTheOldPairs() throws {
        let sources = [try zip("table.limedb", [("custom.db", try mappingDatabase())]),
                       try zip("noise.limedb", [("related.db", noise(20_000))]),
                       try file("noise.db", noise(20_000)),
                       try zip("empty.limedb", [("related.db", try relatedDatabase(columns: "score INTEGER, basescore INTEGER"))])]
        for source in sources {
            XCTAssertThrowsError(try server.importDbRelated(sourcedb: source), source.lastPathComponent)
            try assertUserDataComplete()
        }
    }

    /// A limit on the size of a file gives SQLite the same kind of write error as a full disk.
    func testFault5ImportOfRelatedOnFullDiskKeepsTheOldPairs() throws {
        let source = try file("large.db", relatedDatabase(columns: "score INTEGER, basescore INTEGER", """
            WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 60000)
            INSERT INTO related (pword, cword, score, basescore) SELECT '字' || i, '詞' || i, 0, i FROM n
            """))
        var error: Error?
        try withFileSizeLimit(512 * 1024) {
            do { try server.importDbRelated(sourcedb: source) } catch let thrown { error = thrown }
        }
        XCTAssertNotNil(error, "the user must see an error")
        try assertUserDataComplete()
    }

    func testFault14ImportOfRelatedKeepsLearnedAndAddedPairs() throws {
        let source = try file("related.db", relatedDatabase(columns: "basescore INTEGER, score INTEGER", """
            INSERT INTO related (pword, cword, score, basescore) VALUES ('甲', '乙', 0, 100);
            INSERT INTO related (pword, cword, score, basescore) VALUES ('萊', '姆', 2, 50);
            """))

        try server.importDbRelated(sourcedb: source)

        XCTAssertEqual(try relatedRows(coldURL), ["甲乙|0", "萊加|0", "萊姆|9"])
        XCTAssertEqual(try strings("SELECT basescore FROM related WHERE cword = '姆'", in: coldURL), ["50"])
    }

    /// The usual case in the app: the table has the words that LIME supplies, and the start does not bring them back.
    func testImportOfRelatedOverTheSuppliedWordsKeepsThoseOfTheUser() async throws {
        try useNoModel()
        try execute("DELETE FROM related", in: coldURL)
        let controller = await makeController()
        await controller.seedRelatedIfNeeded()
        let supplied = try relatedRows(coldURL).count
        XCTAssertGreaterThan(supplied, 10_000)
        try execute("""
            UPDATE related SET score = 3 WHERE _id = (SELECT MIN(_id) FROM related);
            INSERT INTO related (pword, cword, score, basescore) VALUES ('萊', '加', 0, 0), ('萊', '姆', 9, 0);
            """, in: coldURL)
        let learned = try strings("SELECT pword || cword || '|3' FROM related WHERE score = 3", in: coldURL)
        XCTAssertEqual(learned.count, 1)
        let source = try zip("related.limedb", [("related.db", try relatedDatabase(
            columns: "score INTEGER, basescore INTEGER",
            "INSERT INTO related (pword, cword, score, basescore) VALUES ('甲', '乙', 0, 100)"))])

        try server.importDbRelated(sourcedb: source)
        await controller.seedRelatedIfNeeded()

        XCTAssertEqual(try relatedRows(coldURL).sorted(), (["甲乙|0"] + userRelated + learned).sorted())
    }

    /// The table of LIME 6 can come before `lime.db` has it. A file import must know its numbers too.
    func testImportOfRelatedKnowsTheNumbersOfEveryReleasedTable() throws {
        let numbers = try LimeDB.releasedRelated().filter { $0.name == "符\t合" }.map(\.number).sorted()
        XCTAssertGreaterThan(numbers.count, 1, "the old and the new table have another number")
        let source = try file("related.db", relatedDatabase(columns: "score INTEGER, basescore INTEGER",
            "INSERT INTO related (pword, cword, score, basescore) VALUES ('甲', '乙', 0, 100)"))
        let own = try XCTUnwrap(numbers.last) + 1

        for (number, stays) in numbers.map({ ($0, false) }) + [(own, true)] {
            try execute("""
                DELETE FROM related WHERE pword = '符';
                INSERT INTO related (pword, cword, score, basescore) VALUES ('符', '合', 0, \(number));
                """, in: coldURL)
            try server.importDbRelated(sourcedb: source)
            XCTAssertEqual(try strings("SELECT basescore FROM related WHERE pword = '符'", in: coldURL),
                           stays ? [String(own)] : [])
        }
    }

    /// Pairs that the keyboard has learned but not yet handed to the app are also of the user.
    func testFault14ImportKeepsPairsThatOnlyTheKeyboardHas() throws {
        let hotServer = try makeHotCopy()
        XCTAssertGreaterThanOrEqual(
            try XCTUnwrap(hotServer._datasourceForTesting).addOrUpdateRelatedPhraseRecord("丙", "丁"), 0)
        let source = try file("related.db", relatedDatabase(columns: "basescore INTEGER, score INTEGER",
            "INSERT INTO related (pword, cword, score, basescore) VALUES ('甲', '乙', 0, 100)"))

        try server.importDbRelated(sourcedb: source)
        try engine(hotServer).scanAndApply(hasFullAccess: false)

        // After its first start, the keyboard has its pairs in `ngram`.
        var pairs = try strings("SELECT pword || cword FROM related WHERE pword IN ('甲', '丙')", in: hotURL)
        if try !strings("SELECT name FROM sqlite_master WHERE name = 'ngram'", in: hotURL).isEmpty {
            pairs += try strings("SELECT context || word FROM ngram WHERE context IN ('甲', '丙') AND userscore > 0", in: hotURL)
        }
        XCTAssertEqual(Set(pairs), ["丙丁", "甲乙"])
    }

    // MARK: - The supplied related words
    //
    // iOS has no button for the default related words. It takes them into an empty table, or one time for each new
    // table (below). The number of an edit comes from an Android backup or from a file.

    func testDefaultRelatedDoesNotTouchATableWithPairs() async throws {
        let rows = try putNumbers(in: coldURL)
        // The app has given this database its table already.
        server.defaultDatabaseURL = Bundle.main.url(forResource: "lime", withExtension: "db")
        try execute("""
            CREATE TABLE supplied_version (name TEXT PRIMARY KEY, version INTEGER NOT NULL);
            INSERT INTO supplied_version VALUES ('related', 1000);
            """, in: coldURL)
        let controller = await makeController()
        for _ in 0..<2 {
            await controller.seedRelatedIfNeeded()
            XCTAssertEqual(try numbers(in: coldURL), rows, "app")
        }

        let hotServer = try makeHotCopy(related: ["符合|0", "符咒|2", "符號|0"] + userRelated)
        for _ in 0..<2 {
            _ = try hotServer.prepareKeyboardRuntimeDatabase()
            XCTAssertEqual(try numbers(in: hotURL), rows, "keyboard")
        }
    }

    func testRestoreBringsTheNumbersOfRelatedBackExactly() async throws {
        let rows = try putNumbers(in: coldURL)
        let backup = root.appendingPathComponent("numbers.zip")
        try server.backupDatabase(uri: backup)
        try execute("UPDATE related SET basescore = 1", in: coldURL)

        let result = await makeController().restoreDB(from: backup)

        if case .failure(let error) = result { XCTFail("restore must work: \(error)") }
        XCTAssertEqual(try numbers(in: coldURL), rows)
    }

    /// 號 has the number of the released table, 合 a made-up number of a new table, and 咒 one of the user.
    private func putNumbers(in url: URL) throws -> [String] {
        try execute("""
            DELETE FROM related WHERE pword = '符';
            INSERT INTO related (pword, cword, score, basescore) VALUES
                ('符', '合', 0, 900), ('符', '咒', 2, 701), ('符', '號', 0, 5);
            """, in: url)
        return ["合|0|900", "咒|2|701", "號|0|5"]
    }

    private func numbers(in url: URL) throws -> [String] {
        try strings("""
            SELECT cword || '|' || score || '|' || basescore FROM related
            WHERE pword = '符' ORDER BY basescore DESC
            """, in: url)
    }

    // MARK: - The new related words for a database that exists already
    //
    // The words after 符 have the numbers of the table since 2015: 合 6, 號 5, 碼 4, 咒 3. Those of the new table
    // are made up.

    private func newRelatedTable(version: Int = 100) throws -> URL {
        try file("new-\(UUID().uuidString).db", relatedDatabase(columns: "score INTEGER, basescore INTEGER", """
            INSERT INTO related (pword, cword, score, basescore) VALUES
                ('符', '號', 0, 700), ('符', '甲', 0, 500), ('符', '碼', 0, 300), ('符', '咒', 0, 100);
            CREATE TABLE supplied_version (name TEXT PRIMARY KEY, version INTEGER NOT NULL);
            INSERT INTO supplied_version VALUES ('related', \(version));
            """))
    }

    private func putOldRelated(_ changes: String = "") throws {
        try execute("""
            DELETE FROM related;
            INSERT INTO related (pword, cword, score, basescore) VALUES
                ('符', '合', 0, 6), ('符', '號', 0, 5), ('符', '碼', 0, 4), ('符', '咒', 0, 3);
            """ + changes, in: coldURL)
    }

    private func relatedVersion(_ url: URL) throws -> [String] {
        try strings("SELECT CAST(version AS TEXT) FROM supplied_version WHERE name = 'related'", in: url)
    }

    @discardableResult
    private func updateRelated(from source: URL, beforeCommit: () throws -> Void = {}) throws -> Bool {
        try XCTUnwrap(server._datasourceForTesting).updateSuppliedRelated(from: source, beforeCommit: beforeCommit)
    }

    func testNewRelatedTableReplacesOnlyPairsThatWereNeverPicked() throws {
        try putOldRelated("""
            UPDATE related SET score = 3 WHERE cword IN ('合', '號');
            INSERT INTO related (pword, cword, score, basescore) VALUES
                ('符', '水', 2, 0), ('符', '籙', 0, 0), ('萊', '姆', 0, 50);
            """)

        XCTAssertTrue(try updateRelated(from: newRelatedTable()))

        XCTAssertEqual(try numbers(in: coldURL).sorted(), ["合|3|6", "號|3|700", "水|2|0", "籙|0|0", "甲|0|500",
                                                           "碼|0|300", "咒|0|100"].sorted())
        XCTAssertEqual(try strings("SELECT basescore FROM related WHERE pword = '萊'", in: coldURL), ["50"])
        XCTAssertEqual(try relatedVersion(coldURL), ["100"])
    }

    func testNewRelatedTableKeepsThePlaceOfANumberOfTheUser() throws {
        try putOldRelated("""
            UPDATE related SET basescore = 9 WHERE cword = '咒';
            UPDATE related SET basescore = 1 WHERE cword = '號';
            """)

        XCTAssertTrue(try updateRelated(from: newRelatedTable()))

        XCTAssertEqual(try strings("SELECT cword FROM related WHERE pword = '符' ORDER BY basescore DESC", in: coldURL),
                       ["咒", "甲", "碼", "號"])
        XCTAssertEqual(try strings("""
            SELECT basescore FROM related WHERE cword IN ('甲', '碼') ORDER BY basescore DESC
            """, in: coldURL), ["500", "300"], "the other pairs get the new number")
    }

    func testEachRelatedTableComesOnce() throws {
        try putOldRelated()
        XCTAssertTrue(try updateRelated(from: newRelatedTable()))
        try execute("DELETE FROM related WHERE cword = '甲'", in: coldURL)
        let rows = try numbers(in: coldURL)

        XCTAssertFalse(try updateRelated(from: newRelatedTable()), "a pair that the user removed stays away")
        XCTAssertFalse(try updateRelated(from: newRelatedTable(version: 99)), "an older LIME")
        XCTAssertEqual(try numbers(in: coldURL), rows)
        XCTAssertTrue(try updateRelated(from: newRelatedTable(version: 101)))
    }

    func testStopDuringTheRelatedUpdateKeepsTheOldTable() throws {
        try putOldRelated()
        let rows = try numbers(in: coldURL)
        struct Stop: Error {}

        XCTAssertThrowsError(try updateRelated(from: newRelatedTable()) { throw Stop() })
        XCTAssertEqual(try numbers(in: coldURL), rows)
        XCTAssertTrue(try updateRelated(from: newRelatedTable()), "the next start begins again")
    }

    /// The keyboard has picks that the app does not have yet, also of pairs that the new table no longer has.
    func testKeyboardGetsTheNewRelatedTableAndKeepsItsPicks() throws {
        try useNoModel() // With it, the pairs are in ngram.
        try putOldRelated()
        try server.publishPendingEditorChanges()
        let hotServer = try makeHotCopy(related: ["符合|0", "符咒|0", "符碼|0", "符號|0"])
        let keyboard = try XCTUnwrap(hotServer._datasourceForTesting)
        for second in ["合", "號", "水"] {
            XCTAssertGreaterThanOrEqual(keyboard.addOrUpdateRelatedPhraseRecord("符", second), 0)
        }

        try updateRelated(from: newRelatedTable())
        // The app stopped here. Its next start publishes the table.
        try server.publishPendingEditorChanges()
        try engine(hotServer).scanAndApply(hasFullAccess: false)

        XCTAssertEqual(try strings("SELECT cword || '|' || score FROM related WHERE pword = '符'", in: hotURL).sorted(),
                       ["合|1", "號|1", "水|1", "甲|0", "碼|0", "咒|0"].sorted())
        XCTAssertEqual(try strings("SELECT basescore FROM related WHERE cword = '號'", in: hotURL), ["700"])
        XCTAssertEqual(try relatedVersion(hotURL), ["100"], "a backup comes from the keyboard")
    }

    func testRestoredOldBackupGetsTheNewRelatedTable() async throws {
        try putOldRelated("UPDATE related SET score = 3 WHERE cword = '合';")
        let backup = root.appendingPathComponent("old.zip")
        try server.backupDatabase(uri: backup)
        let source = try newRelatedTable()
        XCTAssertTrue(try updateRelated(from: source))
        server.defaultDatabaseURL = source
        // This is the update of a build without the model.
        let supplied = SuppliedDatabase.url
        SuppliedDatabase.url = shipped
        defer { SuppliedDatabase.url = supplied }

        if case .failure(let error) = await makeController().restoreDB(from: backup) {
            XCTFail("restore must work: \(error)")
        }

        XCTAssertEqual(try relatedVersion(coldURL), ["100"])
        XCTAssertEqual(try numbers(in: coldURL).sorted(), ["合|3|6", "號|0|700", "甲|0|500", "碼|0|300", "咒|0|100"].sorted())
    }

    /// The default words come into an empty table together with their number.
    func testSeededRelatedTableNeedsNoUpdate() throws {
        try execute("DELETE FROM related", in: coldURL)
        try server.importDbRelated(sourcedb: newRelatedTable())
        XCTAssertEqual(try relatedVersion(coldURL), ["100"])
        XCTAssertFalse(try updateRelated(from: newRelatedTable()))
    }

    // MARK: - Faults 11 and 14b

    func testFault11PickIsLearnedWhileAnotherConnectionWritesForAMoment() throws {
        let datasource = try XCTUnwrap(server._datasourceForTesting)
        let other = try DatabaseQueue(path: coldURL.path)
        let locked = expectation(description: "locked")
        let done = expectation(description: "done")
        DispatchQueue.global().async {
            try? other.writeWithoutTransaction { db in
                try db.inTransaction(.immediate) {
                    locked.fulfill()
                    Thread.sleep(forTimeInterval: 0.3)
                    return .commit
                }
            }
            done.fulfill()
        }
        wait(for: [locked], timeout: 5)
        let score = datasource.addOrUpdateRelatedPhraseRecord("丙", "丁")
        wait(for: [done], timeout: 5)

        XCTAssertGreaterThan(score, 0, "the pick is lost")
    }

    /// iOS can release the closed keyboard while an earlier learning job still waits.
    func testWordsAreLearnedAfterTheKeyboardIsReleased() throws {
        var hotServer: DBServer? = try makeHotCopy()
        _ = try hotServer?.runFirstStart()
        var search: SearchServer? = try searchServerWithPickedWords(XCTUnwrap(hotServer))
        weak var released = search
        let unlock = try lockForWriting(hotURL)
        search?.learnRelatedPhraseAndUpdateScore(Mapping(id: 1, code: "zzq", word: "測試", score: 7, baseScore: 0))
        let done = expectation(description: "the learning job ended")
        search?.postFinishInput { done.fulfill() }
        search = nil
        hotServer = nil
        unlock(0.3)
        wait(for: [done], timeout: 30)
        let end = Date() + 5
        while released != nil, Date() < end { Thread.sleep(forTimeInterval: 0.01) }
        XCTAssertNil(released, "the keyboard is not released, so this test proves nothing")
        // The search is gone before its last thread has closed the database.
        let closed = Date() + 30
        while isOpen(hotURL), Date() < closed { Thread.sleep(forTimeInterval: 0.01) }
        XCTAssertFalse(isOpen(hotURL), "the released keyboard keeps its database open")
        let phrases = try ngramRows(hotURL)
        XCTAssertTrue(phrases.contains("甲乙|1"), "the phrase is lost: \(phrases)")
    }

    /// The sync can write a large table for several seconds.
    func testWordsAreLearnedAfterAnotherConnectionWroteForALongTime() throws {
        let hotServer = try makeHotCopy()
        _ = try hotServer.runFirstStart()
        let search = try searchServerWithPickedWords(hotServer)
        for (id, code, word) in [(Int64(1), "zzq", "測試"), (2, "a", "甲")] {
            search.learnRelatedPhraseAndUpdateScore(Mapping(id: id, code: code, word: word, score: 7, baseScore: 0,
                                                            recordType: Mapping.RecordType.exactMatchToCode))
        }
        let unlock = try lockForWriting(hotURL)
        let done = expectation(description: "the learning job ended")
        search.postFinishInput { done.fulfill() }
        unlock(12)
        wait(for: [done], timeout: 40)
        let phrases = try ngramRows(hotURL)
        XCTAssertTrue(phrases.contains("甲乙|1"), "the phrase is lost: \(phrases)")
        // lime-core has the pairs when the first start of the app came before this copy.
        let inCore = try strings("SELECT name FROM sqlite_master WHERE name = 'ngram'", in: hotURL).isEmpty
            ? [] : strings("SELECT context || word || '|' || userscore FROM ngram WHERE context <> ''", in: hotURL)
        let pairs = try relatedRows(hotURL) + inCore
        XCTAssertTrue(pairs.contains("測試甲|1"), "the pair is lost: \(pairs)")
    }

    /// The keyboard opens again while the learning of the last input still waits.
    func testSearchGoesOnWhileLearningWaits() throws {
        let hotServer = try makeHotCopy()
        let search = try searchServerWithPickedWords(hotServer)
        for (id, code, word) in [(Int64(1), "zzq", "測試"), (2, "a", "甲")] {
            search.learnRelatedPhraseAndUpdateScore(Mapping(id: id, code: code, word: word, score: 7, baseScore: 0,
                                                            recordType: Mapping.RecordType.exactMatchToCode))
        }
        let unlock = try lockForWriting(hotURL)
        let done = expectation(description: "the learning job ended")
        search.postFinishInput { done.fulfill() }
        Thread.sleep(forTimeInterval: 0.5)

        let start = Date()
        _ = try hotServer.prepareKeyboardRuntimeDatabase()
        XCTAssertTrue(try wordsForKeys(hotServer).contains("測試"))
        XCTAssertLessThan(Date().timeIntervalSince(start), 8, "the keyboard waits for the learning job")

        unlock(0)
        wait(for: [done], timeout: 40)
    }

    @MainActor
    func testWordsAreLearnedWhenASyncReplacesTheSearchServer() throws {
        _ = try makeHotCopy()
        // Only the test target has the view controller, so it needs the classes of the test target.
        let hotServer = LimeTests.DBServer(_testDatabaseDirectory: hotDir, tracksHotLearning: true)
        let search = try hotServer.prepareKeyboardRuntimeDatabase().searchServer
        search.setTableName("custom")
        search.learnPhrasePref = true
        search.addLDPhrase(LimeTests.Mapping(id: 1, code: "a", word: "甲", score: 1, baseScore: 1), ending: false)
        search.addLDPhrase(LimeTests.Mapping(id: 2, code: "b", word: "乙", score: 1, baseScore: 1), ending: true)
        let controller = KeyboardViewController()
        controller._testConfigureDeclaredEndkeyPath(
            imkeys: "", limeendkey: "", composing: "",
            candidateBar: CandidateBarView(frame: CGRect(x: 0, y: 0, width: 320, height: 44)),
            searchServer: search)
        controller.useSearchServer(try hotServer.prepareKeyboardRuntimeDatabase().searchServer)
        _ = try hotServer.runFirstStart()
        let learned = expectation(for: NSPredicate { [self] _, _ in
            (try? ngramRows(hotURL))?.contains("甲乙|1") == true
        }, evaluatedWith: nil)
        wait(for: [learned], timeout: 10)
    }

    /// A sync replaces the table while the pick waits. The row number of the picked word then belongs to another word.
    func testPickRaisesItsOwnWordAfterASyncReplacedTheTable() throws {
        try useNoModel() // With it, a pick has no row number.
        let hotServer = try makeHotCopy()
        let search = try hotServer.prepareKeyboardRuntimeDatabase().searchServer
        search.setTableName("custom")
        // Within a second SQLite itself waits. After it, the learning job tries again.
        for seconds in [0.3, 4] {
            try execute("DELETE FROM custom; INSERT INTO custom (_id, code, word, score) VALUES (1, 'zzq', '測試', 7)", in: hotURL)
            let unlock = try lockForWriting(hotURL, """
                DELETE FROM custom;
                INSERT INTO custom (_id, code, word, score) VALUES (1, 'other', '別', 3), (2, 'zz', '測試', 4), (3, 'zzq', '測試', 5);
                """)
            search.learnRelatedPhraseAndUpdateScore(Mapping(id: 1, code: "zzq", word: "測試", score: 7, baseScore: 0))
            let done = expectation(description: "the learning job ended")
            search.postFinishInput { done.fulfill() }
            unlock(seconds)
            wait(for: [done], timeout: 40)
            XCTAssertEqual(try tableRows(hotURL), ["other|別|3", "zz|測試|4", "zzq|測試|6"], "after \(seconds) seconds")
            XCTAssertEqual(try strings("SELECT k1 || k2 FROM learn_outbox", in: hotURL), ["zzq測試"], "the app gets another word")
        }
    }

    /// The keyboard kept the scores of the pairs by row number.
    func testPairKeepsItsOwnScoreAfterASyncReplacedTheTable() throws {
        try useNoModel() // With it, a pair has no row number.
        let keyboard = try XCTUnwrap(try makeHotCopy()._datasourceForTesting)
        XCTAssertEqual(keyboard.addOrUpdateRelatedPhraseRecord("萊", "姆"), 10)
        let row = try XCTUnwrap(try strings("SELECT CAST(_id AS TEXT) FROM related WHERE cword = '姆'", in: hotURL).first)
        try execute("DELETE FROM related; INSERT INTO related (_id, pword, cword, score) VALUES (\(row), '萊', '加', 0)", in: hotURL)
        XCTAssertEqual(keyboard.addOrUpdateRelatedPhraseRecord("萊", "加"), 1)
        XCTAssertEqual(try relatedRows(hotURL), ["萊加|1"])
    }

    /// A row number of the related words must never be used in the table of the input method.
    func testPickedRelatedWordRaisesNoWordOfTheInputMethod() throws {
        let hotServer = try makeHotCopy()
        let search = try hotServer.prepareKeyboardRuntimeDatabase().searchServer
        search.setTableName("custom")
        try execute("""
            DELETE FROM custom; INSERT INTO custom (_id, code, word, score) VALUES (1, 'other', '別', 3);
            DELETE FROM related; INSERT INTO related (_id, pword, cword, score) VALUES (1, '萊', '姆', 5);
            """, in: hotURL)
        let picked = try XCTUnwrap(search.getRelatedByWord("萊").first)
        XCTAssertEqual(picked.word, "姆")
        search.learnRelatedPhraseAndUpdateScore(picked)
        let done = expectation(description: "the learning job ended")
        search.postFinishInput { done.fulfill() }
        wait(for: [done], timeout: 40)
        XCTAssertEqual(try tableRows(hotURL), ["other|別|3"])
        // LIME makes the list of the learned words when it notes the first one.
        if try !strings("SELECT name FROM sqlite_master WHERE name = 'learn_outbox'", in: hotURL).isEmpty {
            XCTAssertEqual(try strings("SELECT k1 || k2 FROM learn_outbox WHERE tbl = 'custom'", in: hotURL), [])
        }
    }

    /// The same cases as learnedPairsOfEveryKindOfPick on Android. 甲乙 is a typed word, 甲乙>丙 the suggestion 丙 after 甲乙,
    /// and =cl are typed keys. The pair of a suggestion rises at the pick, and each two words are a pair at the end of the input.
    func testLearnedPairsOfEveryKindOfPick() throws {
        try useNoModel()
        let hotServer = try makeHotCopy()
        let start = "甲乙丙5 乙丁5 丙戊5"
        let cases: [(picks: String, learns: Bool, atPick: String, atEnd: String)] = [
            ("甲乙 甲乙>丙", true, "甲乙丙6 乙丁5 丙戊5", "甲乙丙7 乙丁5 丙戊5"),
            ("甲乙 甲乙>丁", true, "甲乙丙5 乙丁6 丙戊5", "甲乙丙5 乙丁6 丙戊5 甲乙丁1"),
            ("甲乙 甲乙>丙 丙>戊", true, "甲乙丙6 乙丁5 丙戊6", "甲乙丙7 乙丁5 丙戊7"),
            ("甲乙>丙", true, "甲乙丙6 乙丁5 丙戊5", "甲乙丙6 乙丁5 丙戊5"),
            ("甲乙>丙 己", true, "甲乙丙6 乙丁5 丙戊5", "甲乙丙6 乙丁5 丙戊5 丙己1"),
            ("甲乙>丙 =cl", true, "甲乙丙6 乙丁5 丙戊5", "甲乙丙6 乙丁5 丙戊5"),
            ("甲乙 丙", true, start, "甲乙丙6 乙丁5 丙戊5"),
            ("甲乙 己", true, start, start + " 甲乙己1"),
            ("甲乙 =cl", true, start, start),
            // Without 啟動自建關聯字 LIME makes no pairs, but a pick still counts, as in the table of the input method.
            ("甲乙 甲乙>丙", false, "甲乙丙6 乙丁5 丙戊5", "甲乙丙6 乙丁5 丙戊5"),
            ("甲乙 丙", false, start, start),
        ]
        for (picks, learns, atPick, atEnd) in cases {
            let search = try hotServer.prepareKeyboardRuntimeDatabase().searchServer
            search.setTableName("custom")
            search.candidateSuggestion = learns
            try execute("""
                DELETE FROM related;
                INSERT INTO related (_id, pword, cword, score) VALUES (1, '甲乙', '丙', 5), (2, '乙', '丁', 5), (3, '丙', '戊', 5);
                """, in: hotURL)
            func pairs() throws -> String {
                try strings("SELECT pword || cword || score FROM related ORDER BY _id", in: hotURL).joined(separator: " ")
            }
            for pick in picks.components(separatedBy: " ") {
                let parts = pick.components(separatedBy: ">")
                if parts.count == 2 {
                    search.learnRelatedPhraseAndUpdateScore(
                        try XCTUnwrap(search.getRelatedByWord(parts[0]).first { $0.word == parts[1] }, picks))
                } else {
                    let isKeys = pick.hasPrefix("="), word = isKeys ? String(pick.dropFirst()) : pick
                    search.learnRelatedPhraseAndUpdateScore(Mapping(
                        id: 0, code: isKeys ? word : "zz", word: word, score: 0, baseScore: 0,
                        recordType: isKeys ? Mapping.RecordType.composingCode : Mapping.RecordType.exactMatchToCode))
                }
            }
            let name = picks + (learns ? "" : ", no new pairs")
            let end = Date().addingTimeInterval(2)
            while try pairs() != atPick, Date() < end { Thread.sleep(forTimeInterval: 0.02) }
            XCTAssertEqual(try pairs(), atPick, "at the pick: \(name)")
            let done = expectation(description: "the learning job ended")
            search.postFinishInput { done.fulfill() }
            wait(for: [done], timeout: 40)
            XCTAssertEqual(try pairs(), atEnd, "at the end: \(name)")
        }
        XCTAssertEqual(try strings("SELECT k1 || k2 FROM learn_outbox WHERE tbl = 'related'", in: hotURL).sorted(),
                       ["甲乙丙", "甲乙丁", "丙戊", "丙己", "甲乙己", "乙丁"].sorted(), "the app gets other pairs")
    }

    /// The default table of LIME 6.1.38 has some pairs twice. A pair that a sync removed after the search must not come back.
    func testPickedSuggestionRaisesOnlyTheShownPair() throws {
        try useNoModel()
        let hotServer = try makeHotCopy()
        let search = try hotServer.prepareKeyboardRuntimeDatabase().searchServer
        search.setTableName("custom")
        try execute("""
            DELETE FROM related;
            INSERT INTO related (_id, pword, cword, score, basescore) VALUES
                (1, '咖', '啡', 0, 5), (2, '咖', '啡', 0, 100), (3, '咖', '哩', 0, 50);
            """, in: hotURL)
        let shown = search.getRelatedByWord("咖")
        XCTAssertEqual(shown.map(\.word), ["啡", "哩"])
        try execute("UPDATE related SET cword = '廳' WHERE _id = 3", in: hotURL)
        for picked in shown {
            search.learnRelatedPhraseAndUpdateScore(picked)
            let done = expectation(description: "the learning job ended")
            search.postFinishInput { done.fulfill() }
            wait(for: [done], timeout: 40)
        }
        XCTAssertEqual(try strings("SELECT cword || basescore || '|' || score FROM related ORDER BY _id", in: hotURL),
                       ["啡5|0", "啡100|1", "廳50|0"])
    }

    /// The user has picked 甲 (a) and 乙 (b), and the keyboard has not learned the phrase yet.
    private func searchServerWithPickedWords(_ hotServer: DBServer) throws -> SearchServer {
        let search = try hotServer.prepareKeyboardRuntimeDatabase().searchServer
        search.setTableName("custom")
        search.learnPhrasePref = true
        search.addLDPhrase(Mapping(id: 1, code: "a", word: "甲", score: 1, baseScore: 1), ending: false)
        search.addLDPhrase(Mapping(id: 2, code: "b", word: "乙", score: 1, baseScore: 1), ending: true)
        return search
    }

    /// Another connection writes until the given number of seconds after the returned function is called.
    private func lockForWriting(_ url: URL, _ sql: String = "", as kind: Database.TransactionKind = .immediate) throws -> (TimeInterval) -> Void {
        // LIME can still be writing at this moment.
        var configuration = Configuration()
        configuration.busyMode = .timeout(4)
        let other = try DatabaseQueue(path: url.path, configuration: configuration)
        let locked = expectation(description: "locked"), goOn = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            do {
                try other.writeWithoutTransaction { db in
                    try db.inTransaction(kind) {
                        if !sql.isEmpty { try db.execute(sql: sql) }
                        locked.fulfill()
                        _ = goOn.wait(timeout: .now() + 30)
                        return .commit
                    }
                }
            } catch {
                print("The other connection cannot write: \(error)")
            }
        }
        wait(for: [locked], timeout: 5)
        return { seconds in DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { goOn.signal() } }
    }

    /// The keyboard opens while a large table is taken over. Without the check before the write it had no input methods.
    func testFault11KeyboardOpensWhileAnotherConnectionWritesForALongTime() throws {
        let hotServer = try makeHotCopy()
        _ = try hotServer.prepareKeyboardRuntimeDatabase()
        let other = try DatabaseQueue(path: hotURL.path)
        let locked = expectation(description: "locked"), done = expectation(description: "done")
        let goOn = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            try? other.writeWithoutTransaction { db in
                try db.inTransaction(.immediate) {
                    try db.execute(sql: "UPDATE custom SET score = score")
                    locked.fulfill()
                    _ = goOn.wait(timeout: .now() + 20)
                    return .commit
                }
            }
            done.fulfill()
        }
        wait(for: [locked], timeout: 5)
        defer {
            goOn.signal()
            wait(for: [done], timeout: 5)
        }

        let start = Date()
        let keyboard = DBServer(_testDatabaseDirectory: hotDir, tracksHotLearning: true)
        XCTAssertNoThrow(try keyboard.prepareKeyboardRuntimeDatabase())
        // Every write that is not needed would wait 1 second.
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.9)
        XCTAssertEqual(try wordsForKeys(keyboard), ["測試"])
    }

    /// Input without tones is searched in code3r. The keyboard may have learned the word without it.
    func testLearnedWordOfPhoneticKeepsItsTonelessCode() throws {
        let hotServer = try makeHotCopy()
        let table = try zip("phonetic.limedb", [("custom.db", try mappingDatabase())])
        try importDatabaseFile(server: server, url: table, tableName: "phonetic", restoreLearning: false)
        try engine(hotServer).scanAndApply(hasFullAccess: false)
        try XCTUnwrap(hotServer._datasourceForTesting).addOrUpdateMappingRecord("phonetic", "cl3", "好", 8)
        try execute("UPDATE phonetic SET code3r = NULL", in: hotURL)

        try importDatabaseFile(server: server, url: table, tableName: "phonetic", restoreLearning: true)
        try engine(hotServer).scanAndApply(hasFullAccess: false)

        XCTAssertEqual(try strings("SELECT word || '|' || score || '|' || IFNULL(code3r, '-') FROM phonetic WHERE word = '好'",
                                   in: hotURL), ["好|8|cl"])
    }

    /// Every released table of 注音 names the layout of 標準. The keyboard then showed 標準, and LIME read 許氏 or 倚天 26.
    func testImportedPhoneticTableGetsTheLayoutOfTheChosenType() throws {
        let cases: [(String?, String)] = [
            (nil, "phonetic"), ("standard", "phonetic"), ("et_41", "phoneticet41"), ("phoneticet41", "phoneticet41"),
            ("eten26", "limenum"), ("eten26_symbol", "et26"), ("hsu", "limenum"), ("hsu_symbol", "hsu"),
        ]
        let text = try file("phonetic.txt", Data("su3|你\ncl3|好\n".utf8))
        for (type, expected) in cases {
            let defaults = try usePhoneticType(type)
            for keepLearned in [false, true] {
                for named in ["phonetic", "lime_phonetic", nil] {
                    let name = "\(type ?? "new user"), file with \(named ?? "no layout"), keep learned words: \(keepLearned)"
                    let table = try phoneticTable(layout: named)
                    try importDatabaseFile(server: server, url: table, tableName: "phonetic", restoreLearning: keepLearned)
                    XCTAssertEqual(try phoneticLayouts(), [expected], name)

                    try server.performTableLifecycleMutation(.delete(table: "phonetic", preserveLearning: keepLearned,
                                                                     publishImmediately: true))
                    XCTAssertEqual(try phoneticLayouts(), [], name)
                    try importDatabaseFile(server: server, url: table, tableName: "phonetic", restoreLearning: keepLearned)
                    XCTAssertEqual(try phoneticLayouts(), [expected], "\(name), installed again")
                }
                try server.importTxtFile(at: text.path, tableName: "phonetic", preserveLearning: keepLearned, progress: nil)
                XCTAssertEqual(try phoneticLayouts(), [expected], "\(type ?? "new user"), text file")
            }
            XCTAssertEqual(defaults.string(forKey: "phonetic_keyboard_type"), type)
        }
    }

    /// A table can name another layout on purpose. It stays, and LIME reads the keys as they show.
    func testLayoutThatAPhoneticTableNamesOnPurposeStays() throws {
        let cases: [(String?, String, String?)] = [
            ("standard", "hsu", "hsu_symbol"), (nil, "hsu", "hsu_symbol"), ("hsu", "hsu", "hsu"),
            ("hsu", "phoneticet41", "et_41"), ("et_41", "et26", "eten26_symbol"),
            ("hsu", "lime", "hsu"), ("standard", "limenum", "standard"),
        ]
        for (type, layout, expected) in cases {
            let defaults = try usePhoneticType(type)
            try importDatabaseFile(server: server, url: phoneticTable(layout: layout), tableName: "phonetic")
            XCTAssertEqual(try phoneticLayouts(), [layout], "\(type ?? "new user")")
            XCTAssertEqual(defaults.string(forKey: "phonetic_keyboard_type"), expected, "\(type ?? "new user") with \(layout)")
        }
    }

    /// LIME 6.1.38 saved the picked type with an older layout, mostly the one of 標準.
    func testRestoredIphoneBackupGetsTheLayoutOfItsType() async throws {
        let settings = try XCTUnwrap(UserDefaults(suiteName: LIMEPreferenceManager.suiteName))
        let before = settings.string(forKey: "phonetic_keyboard_type")
        defer { settings.set(before, forKey: "phonetic_keyboard_type") }
        for (source, type, layout, expected) in [
            ("ios", "et_41", "phonetic", "phoneticet41"), ("ios", "hsu", "phonetic", "limenum"),
            ("ios", "hsu_symbol", "phonetic", "hsu"), ("ios", "eten26", "phonetic", "limenum"),
            ("ios", "eten26_symbol", "phonetic", "et26"), ("ios", "standard", "phonetic", "phonetic"),
            ("ios", "hsu", "lime", "lime"), ("ios", "et_41", "phoneticet41", "phoneticet41"),
            ("android", "hsu", "phonetic", "phonetic"),
        ] {
            let name = "\(source), \(type) with \(layout)"
            let database = try file("\(UUID()).db", try otherLimeDatabase())
            try execute("""
                DELETE FROM im WHERE code = 'phonetic';
                INSERT INTO im (code, title, desc, keyboard) VALUES ('phonetic', 'keyboard', 'x', '\(layout)');
                """, in: database)
            let manifest = Data(#"{"schema":1,"sourcePlatform":"\#(source)","preferences":{"phonetic_keyboard_type":"\#(type)"}}"#.utf8)
            let backup = try zip("\(UUID()).zip", [("lime.db", try Data(contentsOf: database)), ("preferences/lime_prefs.json", manifest)])
            let result = await makeController().restoreDB(from: backup)
            if case .failure(let error) = result { XCTFail("\(name): \(error)") }
            XCTAssertEqual(settings.string(forKey: "phonetic_keyboard_type"), type, name)
            XCTAssertEqual(try phoneticLayouts(), [expected], name)
        }
    }

    private func usePhoneticType(_ type: String?) throws -> UserDefaults {
        let name = "test.data.safety.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        if let type { defaults.set(type, forKey: "phonetic_keyboard_type") }
        server.preferences = LimeIME.LIMEPreferenceManager(defaults: defaults)
        return defaults
    }

    private func phoneticTable(layout: String?) throws -> URL {
        let row = layout.map {
            "INSERT INTO im (code, title, desc, keyboard) VALUES ('phonetic', 'keyboard', 'x', '\($0)');"
        }
        let name = UUID().uuidString
        return try file("\(name).limedb", database("\(name).db", """
            CREATE TABLE phonetic (_id INTEGER PRIMARY KEY AUTOINCREMENT, code TEXT, word TEXT, score INTEGER, basescore INTEGER);
            CREATE TABLE im (_id INTEGER PRIMARY KEY AUTOINCREMENT, code TEXT, title TEXT, desc TEXT,
                             keyboard TEXT, disable BOOLEAN, selkey TEXT, endkey TEXT, spacestyle TEXT);
            INSERT INTO phonetic (code, word, score, basescore) VALUES ('su3', '你', 0, 1);
            INSERT INTO im (code, title, desc) VALUES ('phonetic', 'name', '注音輸入法');
            \(row ?? "")
            """))
    }

    private func phoneticLayouts() throws -> [String] {
        try strings("SELECT IFNULL(keyboard, '-') FROM im WHERE code = 'phonetic' AND title = 'keyboard'", in: coldURL)
    }

    /// Import over an installed table with "keep learning", for words only the keyboard knows.
    func testFault14bImportOverInstalledTableKeepsWordsThatOnlyTheKeyboardHas() throws {
        let hotServer = try makeHotCopy()
        try XCTUnwrap(hotServer._datasourceForTesting).addOrUpdateMappingRecord("custom", "hot", "熱", 8)
        // zzq is learned as well, and the app has it already.

        try importDatabaseFile(server: server, url: zip("good.limedb", [("custom.db", try mappingDatabase())]),
                               tableName: "custom", restoreLearning: true)
        try engine(hotServer).scanAndApply(hasFullAccess: false)

        let rows = try tableRows(hotURL)
        XCTAssertEqual(rows, ["abc|新|0", "hot|熱|8", "zzq|測試|7"], "a learned word is lost")

        // With full access, the app gets them as well. Otherwise the next restore of the keyboard loses them.
        try engine(hotServer).scanAndApply(hasFullAccess: true)
        XCTAssertEqual(try tableRows(coldURL), rows)
    }

    /// The second delete finds an empty table. The words that were saved first must stay.
    func testLearnedWordsStaySavedUntilTheyAreBack() throws {
        let hotServer = try makeHotCopy()
        let good = try zip("good.limedb", [("custom.db", try mappingDatabase())])
        for wanted in [false, true] {
            try server.performTableLifecycleMutation(.delete(table: "custom", preserveLearning: true, publishImmediately: true))
            try engine(hotServer).scanAndApply(hasFullAccess: false)
            try importDatabaseFile(server: server, url: good, tableName: "custom", restoreLearning: wanted)
            try engine(hotServer).scanAndApply(hasFullAccess: false)
            if !wanted { XCTAssertEqual(try tableRows(hotURL), ["abc|新|0"], "the user did not want them now") }
        }
        XCTAssertEqual(try tableRows(hotURL), ["abc|新|0", "zzq|測試|7"])
    }

    // MARK: - The app has an older database than the one that the keyboard took over last

    func testALearnedPairOfTheKeyboardReachesAnAppWhoseNumbersWentBackAfterTheFirstStart() throws {
        let hotServer = try makeKeyboardAhead()
        waitForFirstStarts()
        _ = try hotServer.runFirstStart()
        let keyboard = try XCTUnwrap(hotServer._datasourceForTesting)
        XCTAssertFalse(try keyboard.needsFirstStart())
        XCTAssertGreaterThan(keyboard.addOrUpdateRelatedPhraseRecord("丙", "丁"), 0)
        try publishSomethingNew()
        waitForFirstStarts()
        try requestBackup()

        // As the keyboard: the app's tables can need the first start again, and until it ends the pair waits in the keyboard.
        try engine(hotServer).scanAndApply()
        _ = try hotServer.runFirstStart()
        try engine(hotServer).scanAndApply()

        for url in [hotURL, coldURL] {
            XCTAssertEqual(try strings("SELECT word FROM ngram WHERE context = '丙' AND userscore <> 0", in: url), ["丁"],
                           "a learned pair is lost: \(url.path)")
        }
    }

    func testKeyboardFollowsAnAppWhoseNumbersWentBack() throws {
        try useNoModel() // The pairs are in `related`. The next test has them in `ngram`.
        let hotServer = try makeKeyboardAhead {
            _ = try self.server.performEditorMutation(.addRelated(parentWord: "萊", childWord: "塢"))
        }
        let keyboard = try XCTUnwrap(hotServer._datasourceForTesting)
        keyboard.addOrUpdateMappingRecord("custom", "hot", "熱", 8)
        // With the language model, a new pair goes to `ngram`, not to `related`. That depends on the first start of the keyboard.
        let inModel = keyboard.keepsPairsInCore
        XCTAssertGreaterThan(keyboard.addOrUpdateRelatedPhraseRecord("丙", "丁"), 0)
        try publishSomethingNew()
        try requestBackup()

        try engine(hotServer).scanAndApply()

        // The app has 測試 with its score. Only the keyboard has 熱 and 丙丁. 新 was in the lost import, nobody learned it.
        let rows = ["hot|熱|8"] + userTable, related = try relatedRows(hotURL)
        XCTAssertEqual(try tableRows(hotURL), rows)
        XCTAssertEqual(related.filter { !$0.hasPrefix("丙丁|") }, userRelated)
        XCTAssertEqual(related.count, userRelated.count + (inModel ? 0 : 1), "a learned pair is lost")
        XCTAssertEqual(try tableRows(coldURL), rows, "the app must get the learned words")
        XCTAssertEqual(try relatedRows(coldURL), related)
        XCTAssertEqual(try numbersOfTables(hotURL), try numbersOfTables(coldURL))
        XCTAssertEqual(try engine(hotServer).pendingLearningCount(), 0)
        XCTAssertEqual(try tableRows(SyncPaths.backupSnapshot(coldDir)), rows, "a backup must work again")

        if inModel {
            // The app takes the pair of the keyboard after the first start of both. The keyboard runs its own after each sync.
            let pair = "SELECT CAST(userscore AS TEXT) FROM ngram WHERE context='丙' AND word='丁'"
            XCTAssertEqual(try strings(pair, in: hotURL), ["1"], "a learned pair is lost")
            _ = try server.runFirstStart()
            try server.publishColdSnapshot()
            try engine(hotServer).scanAndApply()
            _ = try hotServer.runFirstStart()
            try engine(hotServer).flushPendingLearning()
            XCTAssertEqual(try strings(pair, in: coldURL), ["1"], "the app must get the learned pair")
        }

        // The next change arrives as always.
        _ = try server.performEditorMutation(.addMapping(table: "custom", code: "edit", word: "改"))
        try server.publishPendingEditorChanges()
        try engine(hotServer).scanAndApply()
        XCTAssertEqual(try tableRows(hotURL), ["edit|改|0"] + rows)
    }

    /// Seen on a simulator: the keyboard was ahead by one import of one table, and another new table never arrived.
    /// Neither database had the mark of a restore, and the keyboard had not noted a generation.
    func testNewTableArrivesAlthoughTheNumberOfAnotherOneWentBack() throws {
        let hotServer = try makeKeyboardAhead()
        try importMappings(into: "phonetic")
        try execute("DELETE FROM sync_meta WHERE key = 'epoch_uuid'", in: coldURL)
        try execute("DELETE FROM sync_meta WHERE key IN ('applied_epoch', 'applied_generation')", in: hotURL)
        try server.publishColdSnapshot()

        try engine(hotServer).scanAndApply(hasFullAccess: false)

        XCTAssertEqual(try strings("SELECT word FROM phonetic", in: hotURL), ["新"], "the new table is missing")
        XCTAssertEqual(try tableRows(hotURL), userTable)
        XCTAssertEqual(try numbersOfTables(hotURL), try numbersOfTables(coldURL))
    }

    /// The input method is gone in the app. It must not come back with a few words, but they are not lost.
    func testLearnedWordsWaitIfTheAppHasRemovedTheirTable() throws {
        let hotServer = try makeKeyboardAhead {
            for _ in 0..<3 { try self.importMappings(into: "custom") }
        }
        try XCTUnwrap(hotServer._datasourceForTesting).addOrUpdateMappingRecord("custom", "hot", "熱", 8)
        try server.performTableLifecycleMutation(.delete(table: "custom", preserveLearning: true, publishImmediately: true))
        try publishSomethingNew()

        try engine(hotServer).scanAndApply()
        XCTAssertEqual(try tableRows(hotURL), [])
        XCTAssertEqual(try tableRows(coldURL), [])

        try importMappings(into: "custom", restoreLearning: true)
        try publishSomethingNew()
        try engine(hotServer).scanAndApply()
        XCTAssertTrue(try tableRows(hotURL).contains("hot|熱|8"), "a learned word is lost")
        XCTAssertTrue(try tableRows(coldURL).contains("hot|熱|8"), "the app must get it too")
    }

    func testTableWithAnErrorDoesNotStopTheOthers() throws {
        let hotServer = try makeHotCopy()
        try execute("CREATE TRIGGER refuse BEFORE INSERT ON custom BEGIN SELECT RAISE(ABORT, 'refused'); END", in: hotURL)
        try importMappings(into: "custom")
        try importMappings(into: "phonetic")
        try requestBackup()

        XCTAssertThrowsError(try engine(hotServer).scanAndApply())

        XCTAssertEqual(try strings("SELECT word FROM phonetic", in: hotURL), ["新"], "the table after the error is missing")
        XCTAssertEqual(try tableRows(hotURL), userTable, "the table with the error must stay as it was")
        XCTAssertFalse(FileManager.default.fileExists(atPath: SyncPaths.backupSnapshot(coldDir).path),
                       "a backup without the new table must not look complete")

        // It is tried again without a new change in the app.
        try execute("DROP TRIGGER refuse", in: hotURL)
        try engine(hotServer).scanAndApply()
        XCTAssertEqual(try tableRows(hotURL), ["abc|新|0"])
    }

    /// The keyboard takes over an import, then the app gets the database from before it.
    private func makeKeyboardAhead(also change: () throws -> Void = {}) throws -> DBServer {
        let hotServer = try makeHotCopy()
        let old = root.appendingPathComponent("old.db")
        try DatabaseQueue(path: coldURL.path).writeWithoutTransaction { try $0.execute(sql: "VACUUM INTO ?", arguments: [old.path]) }
        try importMappings(into: "custom")
        try change()
        try server.publishPendingEditorChanges()
        try engine(hotServer).scanAndApply(hasFullAccess: false)
        XCTAssertEqual(try tableRows(hotURL), ["abc|新|0"])

        try XCTUnwrap(server._datasourceForTesting).closeForReplacement()
        try DatabaseFile.replace(coldURL, with: old)
        server = DBServer(_testDatabaseDirectory: coldDir)
        XCTAssertEqual(try tableRows(coldURL), userTable)
        return hotServer
    }

    /// The keyboard looks only at a generation that it has not noted yet. After the way back, the app can reach the same one.
    private func publishSomethingNew() throws {
        let noted = try SyncMetaStore(databaseURL: hotURL).appliedGeneration()
        repeat { try server.publishColdSnapshot() } while try SyncMetaStore(databaseURL: coldURL).generation() == noted
    }

    private func importMappings(into table: String, restoreLearning: Bool = false) throws {
        try importDatabaseFile(server: server, url: zip("\(UUID().uuidString).limedb", [("custom.db", try mappingDatabase())]),
                               tableName: table, restoreLearning: restoreLearning)
    }

    private func numbersOfTables(_ url: URL) throws -> [String] {
        try strings("SELECT key || ' ' || value FROM sync_meta WHERE key LIKE 'rev:%' ORDER BY key", in: url)
    }

    // MARK: - Two publications at the same time

    /// LIME publishes in the background at its start and when the user leaves it, and an import publishes too.
    func testOlderPublicationNeverReplacesTheOneOfAnImport() throws {
        let hotServer = try makeHotCopy()
        _ = try server.performEditorMutation(.addMapping(table: "custom", code: "edit", word: "改"))

        try comeInBetween(.isPublished, of: { try self.server.publishPendingEditorChanges() }) {
            try self.importNewWord(into: "phonetic")
        }

        let snapshot = SyncPaths.coldDB(coldDir)
        XCTAssertEqual(try strings("SELECT word FROM phonetic", in: snapshot), ["新"], "the import is gone again")
        try engine(hotServer).scanAndApply(hasFullAccess: false)
        XCTAssertEqual(try strings("SELECT word FROM phonetic", in: hotURL), ["新"], "the keyboard has no new table")
        XCTAssertEqual(try tableRows(hotURL), ["edit|改|0"] + userTable)
    }

    /// At the first start after an update from 6.1.37 or older, LIME compares all tables with the published file.
    func testImportWorksWhileTheFirstStartAfterAnUpdateCompares() throws {
        let hotServer = try makeHotCopy()
        try server.publishColdSnapshot()
        waitForFirstStarts() // The one of the publication writes the deleted marker again.
        try execute("DELETE FROM sync_meta WHERE key = 'editor_fence_protocol'", in: coldURL)
        try leaveSnapshotOfLime6(coldURL)

        try comeInBetween(.snapshotIsBeingRead, of: { try self.importNewWord(into: "phonetic") }) {
            try self.server.publishPendingEditorChanges()
        }

        XCTAssertEqual(try strings("SELECT word FROM phonetic", in: SyncPaths.coldDB(coldDir)), ["新"])
        try engine(hotServer).scanAndApply(hasFullAccess: false)
        XCTAssertEqual(try strings("SELECT word FROM phonetic", in: hotURL), ["新"])
    }

    func testOldDataIsNotPublishedAgainAfterARestore() throws {
        let backup = root.appendingPathComponent("backup.zip")
        try server.backupDatabase(uri: backup)
        let hotServer = try makeHotCopy()
        _ = try server.performEditorMutation(.addMapping(table: "custom", code: "edit", word: "改"))

        try comeInBetween(.isPublished, of: { try self.server.publishColdSnapshot() }) {
            try self.server.restoreDatabase(srcFilePath: backup.path)
            try self.server.publishColdSnapshot()
        }

        XCTAssertEqual(try tableRows(SyncPaths.coldDB(coldDir)), userTable, "the data from before the restore is back")
        try engine(hotServer).scanAndApply(hasFullAccess: false)
        XCTAssertEqual(try tableRows(hotURL), userTable)
    }

    func testRestoreWaitsForAPublicationThatReadsTheDatabase() throws {
        try useNoModel() // The first start writes and publishes too.
        let backup = root.appendingPathComponent("backup.zip")
        try server.backupDatabase(uri: backup)
        try server.publishColdSnapshot()
        try execute("DELETE FROM sync_meta WHERE key = 'editor_fence_protocol'", in: coldURL)
        try leaveSnapshotOfLime6(coldURL)

        try comeInBetween(.snapshotIsBeingRead, of: { try self.server.publishPendingEditorChanges() }) {
            try self.server.restoreDatabase(srcFilePath: backup.path)
            try self.server.publishColdSnapshot()
        }
        XCTAssertEqual(try tableRows(SyncPaths.coldDB(coldDir)), userTable)
        try assertUserDataComplete()
    }

    func testOlderListOfInputMethodsNeverReplacesTheNewerOne() throws {
        func names() throws -> [String] {
            try JSONDecoder().decode(ImJsonFile.self, from: Data(contentsOf: SyncPaths.imJSON(coldDir))).im
                .filter { $0.title == "name" }.map(\.desc)
        }
        try comeInBetween(.listIsReady, of: { self.server.publishImJson() }) {
            self.server.setImConfig("custom", "name", "我的字根表")
        }
        let list = try names()
        XCTAssertTrue(list.contains("我的字根表"), "the keyboard gets the old list: \(list)")
    }

    // MARK: - The app publishes while the keyboard takes something over

    /// While the keyboard writes learned words into the database of the app, nobody else can write for a moment.
    func testImportIsPublishedWhileTheKeyboardLocksTheDatabase() throws {
        let hotServer = try makeHotCopy()
        try server.publishPendingEditorChanges() // This publishes the marker, so the import only has to compare.

        try lockForWriting(SyncPaths.coldDB(coldDir), as: .exclusive)(0.3)
        XCTAssertNoThrow(try importNewWord(into: "phonetic"), "it did not wait")

        try engine(hotServer).scanAndApply(hasFullAccess: false)
        XCTAssertEqual(try strings("SELECT word FROM phonetic", in: hotURL), ["新"], "the keyboard has no new table")
        XCTAssertEqual(try tableRows(hotURL), userTable)
    }

    func testSearchForUnpublishedChangesWaitsForTheKeyboard() throws {
        try server.publishColdSnapshot()
        _ = try server.performEditorMutation(.addMapping(table: "custom", code: "edit", word: "改"))
        let datasource = try XCTUnwrap(server._datasourceForTesting)

        try lockForWriting(coldURL, as: .exclusive)(0.3)
        XCTAssertTrue(try datasource.hasPendingEditorChanges())
    }

    /// In this mode a reader never stops a writer. In another one, a reader in the same process that can only read lets a
    /// write fail at once with "disk I/O error". The database in the app and a backup are not in this mode.
    func testDatabaseIsInWALModeAfterTheFirstStartARestoreAndAReset() throws {
        let mode = "PRAGMA journal_mode"
        let backup = try file("other.db", otherLimeDatabase())
        let bundled = try XCTUnwrap(Bundle.main.url(forResource: "lime", withExtension: "db"))
        let copy = try file("bundled.db", Data(contentsOf: bundled))
        XCTAssertEqual(try strings(mode, in: backup), ["delete"])
        XCTAssertEqual(try strings(mode, in: copy), ["delete"])

        let newDir = root.appendingPathComponent("new", isDirectory: true)
        let firstStart = DBServer(_testDatabaseDirectory: newDir)
        XCTAssertNotNil(firstStart._datasourceForTesting)
        XCTAssertEqual(try strings(mode, in: newDir.appendingPathComponent("lime.db")), ["wal"], "first start")

        try server.restoreDatabase(srcFilePath: zip("other.zip", [("lime.db", Data(contentsOf: backup))]).path)
        XCTAssertEqual(try tableRows(coldURL), ["other|別|1"])
        XCTAssertEqual(try strings(mode, in: coldURL), ["wal"], "restore")
    }

    /// Runs `first` in the background until `step`. Then `second` runs, and `first` goes on when it has ended. If `second`
    /// has to wait for `first`, as it should, `first` goes on after two seconds.
    private func comeInBetween(_ step: ColdPublisher.Step, of first: @escaping () throws -> Void,
                               _ second: () throws -> Void, line: UInt = #line) throws {
        let reached = DispatchSemaphore(value: 0), secondEnded = DispatchSemaphore(value: 0)
        let done = expectation(description: "the first one ended")
        let lock = NSLock()
        var isFirstCall = true, firstError: Error?
        ColdPublisher.testHook = { now in
            guard now == step else { return }
            lock.lock()
            let stops = isFirstCall
            isFirstCall = false
            lock.unlock()
            guard stops else { return }
            reached.signal()
            _ = secondEnded.wait(timeout: .now() + 2)
            Thread.sleep(forTimeInterval: 0.3) // SQLite learns a little later that its file was replaced.
        }
        defer { ColdPublisher.testHook = nil }
        DispatchQueue.global().async {
            do { try first() } catch { firstError = error }
            done.fulfill()
        }
        XCTAssertEqual(reached.wait(timeout: .now() + 20), .success, "the first one did not come to this step", line: line)
        var secondError: Error?
        do { try second() } catch { secondError = error }
        secondEnded.signal()
        wait(for: [done], timeout: 30)
        XCTAssertNil(firstError, "the first one failed", line: line)
        XCTAssertNil(secondError, "the second one failed", line: line)
    }

    private func importNewWord(into table: String) throws {
        try importDatabaseFile(server: server, url: zip("\(UUID().uuidString).limedb", [("custom.db", try mappingDatabase())]),
                               tableName: table, restoreLearning: false)
    }

    // MARK: - What must be true after a refusal

    private func assertRestoreRefused(_ backup: URL, line: UInt = #line) async throws {
        let result = await makeController().restoreDB(from: backup)
        assertFailure(result, line: line)
        try assertUserDataComplete(line: line)
    }

    /// The screen shows a success for `.success` and the text of the error for `.failure`.
    private func assertFailure<T>(_ result: Result<T, Error>, line: UInt = #line) {
        guard case .failure(let error) = result else {
            return XCTFail("the user must see an error, not a success", line: line)
        }
        XCTAssertNotNil((error as? LocalizedError)?.errorDescription, "the user must see a text of LIME: \(error)", line: line)
    }

    private func assertUserDataComplete(line: UInt = #line) throws {
        XCTAssertEqual(try tableRows(coldURL), userTable, "the table of the user", line: line)
        XCTAssertEqual(try relatedRows(coldURL), userRelated, "the related words of the user", line: line)
        XCTAssertEqual(try strings("SELECT desc FROM im WHERE code = 'custom' AND title = 'name'", in: coldURL),
                       ["我的輸入法"], line: line)
        XCTAssertEqual(try wordsForKeys(server), ["測試"],
                       "the open connection must still find the word", line: line)
    }

    // MARK: - Pages that were open before the data changed

    /// After a restore or a reset, the number of a row on an open page can belong to another pair or word.
    func testOpenPageChangesOnlyItsOwnPair() throws {
        let id = try XCTUnwrap(Int64(strings("SELECT CAST(_id AS TEXT) FROM related WHERE cword = '姆'", in: coldURL)[0]))
        let old = LimeIME.Related(id: id, parentWord: "萊", childWord: "姆", score: 9, baseScore: 0)
        try swapNumbers("related", "cword = '姆'", "cword = '加'")

        _ = try server.performEditorMutation(.updateRelated(id: id, old: old, parentWord: "萊", childWord: "塢"))
        XCTAssertEqual(try relatedRows(coldURL), ["萊加|0", "萊塢|9"])

        assertUnchanged(try server.performEditorMutation(.updateRelated(id: id, old: old, parentWord: "萊", childWord: "茵")))
        assertUnchanged(try server.performEditorMutation(.deleteRelated(id: id, old: old)))
        XCTAssertEqual(try relatedRows(coldURL), ["萊加|0", "萊塢|9"])
    }

    func testOpenPageChangesOnlyItsOwnWord() throws {
        try execute("INSERT INTO custom (code, word, score) VALUES ('abc', '新', 3)", in: coldURL)
        let id = try strings("SELECT CAST(_id AS TEXT) FROM custom WHERE word = '新'", in: coldURL)[0]
        let old = LimeIME.LimeRecord(id: id, code: "abc", word: "新", score: 3)
        try swapNumbers("custom", "word = '新'", "word = '測試'")

        _ = try server.performEditorMutation(.updateMapping(table: "custom", id: id, old: old, code: "xyz", word: "別"))
        XCTAssertEqual(try tableRows(coldURL), ["xyz|別|3"] + userTable)

        assertUnchanged(try server.performEditorMutation(.updateMapping(table: "custom", id: id, old: old, code: "xyz", word: "新")))
        assertUnchanged(try server.performEditorMutation(.deleteMapping(table: "custom", id: id, old: old)))
        XCTAssertEqual(try tableRows(coldURL), ["xyz|別|3"] + userTable)
    }

    /// The word or the pair was picked while the edit page was open. The user changes only the text.
    func testOpenPageKeepsAScoreThatGrew() throws {
        let word = LimeIME.LimeRecord(id: try strings("SELECT CAST(_id AS TEXT) FROM custom", in: coldURL)[0], code: "zzq", word: "測試", score: 7)
        let id = try XCTUnwrap(Int64(strings("SELECT CAST(_id AS TEXT) FROM related WHERE cword = '姆'", in: coldURL)[0]))
        let pair = LimeIME.Related(id: id, parentWord: "萊", childWord: "姆", score: 9, baseScore: 0)
        try execute("UPDATE custom SET score = 12; UPDATE related SET score = 15 WHERE cword = '姆'", in: coldURL)

        _ = try server.performEditorMutation(.updateMapping(table: "custom", id: word.id, old: word, code: "zzx", word: "測試"))
        _ = try server.performEditorMutation(.updateRelated(id: id, old: pair, parentWord: "萊", childWord: "塢"))
        XCTAssertEqual(try tableRows(coldURL), ["zzx|測試|12"])
        XCTAssertEqual(try relatedRows(coldURL), ["萊加|0", "萊塢|15"])
    }

    private func assertUnchanged(_ change: @autoclosure () throws -> Any, line: UInt = #line) {
        XCTAssertThrowsError(try change(), "the user must know that nothing was saved", line: line) {
            guard case LimeIME.DBServerError.recordNotFound = $0 else { return XCTFail("\($0)", line: line) }
        }
    }

    /// As in a restored database: both rows are there, with other numbers.
    private func swapNumbers(_ table: String, _ one: String, _ other: String) throws {
        let first = try strings("SELECT CAST(_id AS TEXT) FROM \(table) WHERE \(one)", in: coldURL)[0]
        let second = try strings("SELECT CAST(_id AS TEXT) FROM \(table) WHERE \(other)", in: coldURL)[0]
        try execute("""
            UPDATE \(table) SET _id = -1 WHERE _id = \(first);
            UPDATE \(table) SET _id = \(first) WHERE _id = \(second);
            UPDATE \(table) SET _id = \(second) WHERE _id = -1;
            """, in: coldURL)
    }

    // MARK: - Export

    /// SQLite does not detach a file inside a transaction. Then every later export of the same run failed.
    func testExportsOneAfterTheOtherAreComplete() throws {
        for order in [["related", "related"], ["custom", "custom"], ["related", "custom"], ["import", "related", "custom"]] {
            let datasource = try LimeDB(path: coldURL.path)
            let server = DBServer(_testDatasource: datasource)
            for (step, table) in order.enumerated() {
                let name = "\(order) \(step)"
                if table == "import" {
                    try execute("CREATE TABLE cj (_id INTEGER PRIMARY KEY, code TEXT, word TEXT, score INTEGER, basescore INTEGER)", in: coldURL)
                    let source = try file("import.db", mappingDatabase())
                    datasource.importDb(sourceFile: source, tableNames: ["cj"], overwriteExisting: true, includeRelated: false)
                    XCTAssertEqual(try strings("SELECT word FROM cj", in: coldURL), ["新"], name)
                    continue
                }
                let target = root.appendingPathComponent("\(UUID()).limedb")
                let export = table == "related" ? server.exportZippedDbRelated(targetFile: target)
                    : server.exportZippedDb(tableName: table, targetDbFile: target)
                let folder = root.appendingPathComponent(UUID().uuidString)
                try FileManager.default.unzipItem(at: XCTUnwrap(export, name), to: folder)
                let database = folder.appendingPathComponent("\(table).db")
                XCTAssertEqual(try table == "related" ? relatedRows(database) : tableRows(database),
                               table == "related" ? userRelated : userTable, name)
            }
        }
        try assertUserDataComplete()
    }

    /// An empty file would look like a good one until the user needs it.
    func testExportThatFailsLeavesNoFile() throws {
        let datasource = try XCTUnwrap(server._datasourceForTesting)
        let target = root.appendingPathComponent("export.limedb")
        func assertNoExport(line: UInt = #line) {
            for export in [server.exportZippedDbRelated(targetFile: target),
                           server.exportZippedDb(tableName: "custom", targetDbFile: target)] {
                XCTAssertNil(export, line: line)
                XCTAssertFalse(FileManager.default.fileExists(atPath: target.path), line: line)
            }
        }
        datasource.holdDBConnection()
        assertNoExport()
        datasource.unHoldDBConnection()
        try assertUserDataComplete()

        try execute("DELETE FROM related; DELETE FROM custom", in: coldURL)
        assertNoExport()
        XCTAssertFalse(server.exportTxtTable(table: "custom", targetFile: target, imConfigList: nil))
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
    }

    // MARK: - No "disk I/O error" while a file is replaced

    /// iOS ends a read with "disk I/O error" ("vnode unlinked while in use") if another file took the place of the open one. So nobody may have
    /// it open at that moment. The keyboard goes on with its own work and with its search during ten restores.
    func testNobodyHasTheDatabaseOpenWhenARestoreReplacesIt() throws {
        try useNoModel() // The first start publishes too.
        let words = (1...10).map { "第\($0)回" }, backups = try words.map { word -> URL in
            try execute("UPDATE custom SET word = '\(word)' WHERE code = 'zzq'", in: coldURL)
            let backup = root.appendingPathComponent("\(word).zip")
            try server.backupDatabase(uri: backup)
            return backup
        }
        try execute("UPDATE custom SET word = '測試' WHERE code = 'zzq'", in: coldURL)
        let hotServer = try makeHotCopy()
        let check = OpenFileCheck()
        defer { check.end() }

        let state = NSLock(), threads = DispatchGroup()
        var isOver = false, problems: [String] = [], found = Set<String>(), exchanges = 0
        func loop(_ work: @escaping () throws -> Void) {
            DispatchQueue.global().async(group: threads) {
                while state.withLock({ !isOver }) {
                    autoreleasepool {
                        do { try work() } catch DBServerError.databaseBusy {} catch { state.withLock { problems.append("\(error)") } }
                    }
                    Thread.sleep(forTimeInterval: 0.002)
                }
            }
        }
        loop { // as the queue of the keyboard: it takes over what is new, and sends what it learned
            try self.engine(hotServer).scanAndApply()
            if let word = try self.wordsForKeys(hotServer).first, let id = try self.strings("SELECT _id FROM custom WHERE code = 'zzq'", in: self.hotURL).first {
                try hotServer._datasourceForTesting?.learnPick(
                    Mapping(id: Int64(id) ?? 0, code: "zzq", word: word, score: 0, baseScore: 0), tableName: "custom", [])
            }
            state.withLock { exchanges += 1 }
        }
        loop { // as the search
            let words = try self.wordsForKeys(hotServer)
            state.withLock { found.formUnion(words) }
        }
        for (word, backup) in Swift.zip(words, backups) {
            try server.restoreDatabase(srcFilePath: backup.path)
            try server.publishColdSnapshot()
            let end = Date() + 20
            while try wordsForKeys(hotServer) != [word] {
                guard Date() < end else { XCTFail("the keyboard does not get \(word)"); break }
                Thread.sleep(forTimeInterval: 0.01)
            }
        }
        state.withLock { isOver = true }
        XCTAssertEqual(threads.wait(timeout: .now() + 30), .success)

        XCTAssertEqual(problems, [])
        XCTAssertEqual(check.open, [])
        XCTAssertGreaterThanOrEqual(check.replacements, 20, "ten in the app and ten in the keyboard")
        XCTAssertTrue(found.isSubset(of: words + ["測試"]), "\(found)")
        XCTAssertGreaterThan(exchanges, 10)
        for url in [coldURL, hotURL] { XCTAssertEqual(try strings("PRAGMA integrity_check", in: url), ["ok"]) }
    }

    /// The keyboard makes its damaged database again from the one of the app, and just then the user restores a backup.
    func testARestoreDuringTheRepairOfTheKeyboardFindsNoOpenFile() throws {
        try useNoModel()
        let hotServer = try makeHotCopy()
        let backup = root.appendingPathComponent("backup.zip")
        try server.backupDatabase(uri: backup)
        let check = OpenFileCheck()
        defer { check.end() }
        for round in 1...10 {
            try hotServer._datasourceForTesting?.closeForReplacement()
            try execute("PRAGMA user_version = 1", in: hotURL) // so that no WAL repairs the damage
            try DatabaseFile.foldIntoOneFile(hotURL)
            try Data("damaged".utf8).write(to: hotURL)
            var isRestored = false
            _ = try TableSyncEngine(appGroupBaseURL: coldDir, hotDatabaseURL: hotURL, dbServer: hotServer, beforeHotRebuildInstallForTest: {
                guard !isRestored else { return }
                isRestored = true
                try self.server.restoreDatabase(srcFilePath: backup.path)
                try self.server.publishColdSnapshot()
            }).scanAndApply()
            XCTAssertTrue(isRestored, "round \(round)")
            XCTAssertEqual(try tableRows(hotURL), userTable, "round \(round)")
        }
        XCTAssertEqual(check.open, [])
        XCTAssertGreaterThanOrEqual(check.replacements, 20)
    }

    // MARK: - Helpers

    /// The same search as in the keyboard, with the connection that is open.
    private func wordsForKeys(_ server: DBServer) throws -> [String] {
        let datasource = try XCTUnwrap(server._datasourceForTesting)
        datasource.setTableName("custom")
        return (datasource.rawQuery("SELECT word FROM custom WHERE code='zzq' ORDER BY _id") ?? []).compactMap { $0["word"] as? String }
    }

    private func makeController() async -> LimeIME.SetupImController {
        let defaults = UserDefaults(suiteName: "test.data.safety.\(UUID().uuidString)")!
        return await LimeIME.SetupImController(dbServer: server,
                                               prefs: LimeIME.LIMEPreferenceManager(defaults: defaults),
                                               progress: LimeIME.ProgressManager())
    }

    private func engine(_ hotServer: DBServer) -> TableSyncEngine {
        TableSyncEngine(appGroupBaseURL: coldDir, hotDatabaseURL: hotURL, dbServer: hotServer)
    }

    /// A keyboard that has taken over everything the app has.
    private func makeHotCopy(related: [String]? = nil) throws -> DBServer {
        _ = try SyncMetaStore(databaseURL: coldURL).replaceEpochUUID()
        try server.publishColdSnapshot()
        // The keyboard starts with the default database.
        _ = try SyncDatabaseBootstrap.ensureKeyboardHotDatabase(
            hotDatabaseURL: hotURL, legacyDatabaseURL: nil, bundledDefaultURL: file("default.db", otherLimeDatabase()))
        let hotServer = DBServer(_testDatabaseDirectory: hotDir, tracksHotLearning: true)
        try engine(hotServer).scanAndApply(hasFullAccess: false)
        XCTAssertEqual(try tableRows(hotURL), userTable)
        XCTAssertEqual(try relatedRows(hotURL), (related ?? userRelated).sorted())
        return hotServer
    }

    private func requestBackup() throws {
        let request = ExportRequest(requestUUID: UUID().uuidString,
                                    expiresAt: Date().addingTimeInterval(60).timeIntervalSince1970)
        try atomicWrite(try JSONEncoder().encode(request), to: SyncPaths.exportRequest(coldDir))
    }

    private static func answerBackupRequest(in base: URL, with database: Data?) async throws {
        let requestURL = SyncPaths.exportRequest(base)
        for _ in 0..<100 {
            if let data = try? Data(contentsOf: requestURL),
               let request = try? JSONDecoder().decode(ExportRequest.self, from: data) {
                if let database { try atomicWrite(database, to: SyncPaths.backupSnapshot(base)) }
                let receipt = ExportReceipt(requestUUID: request.requestUUID, epochUUID: "",
                                            at: Date().timeIntervalSince1970, failed: database == nil)
                try atomicWrite(try JSONEncoder().encode(receipt), to: SyncPaths.receipt(base))
                return
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTFail("no backup request")
    }

    private func addUserData(to url: URL) throws {
        try execute("""
            INSERT INTO custom (code, word, score) VALUES ('zzq', '測試', 7);
            INSERT INTO related (pword, cword, score, basescore) VALUES ('萊', '姆', 9, 0);
            INSERT INTO related (pword, cword, score, basescore) VALUES ('萊', '加', 0, 0);
            DELETE FROM im WHERE code = 'custom';
            INSERT INTO im (code, title, desc) VALUES ('custom', 'name', '我的輸入法');
            """, in: url)
    }

    /// A complete and valid lime.db of somebody else.
    private func otherLimeDatabase(version: Int? = nil) throws -> Data {
        let live = root.appendingPathComponent("\(UUID().uuidString).db")
        let copy = root.appendingPathComponent("\(UUID().uuidString).db")
        let datasource = try LimeDB(path: live.path)
        datasource.addOrUpdateMappingRecord("custom", "other", "別", 1)
        try datasource.exportDB(to: copy.path)
        try datasource.closeForReplacement()
        if let version { try execute("PRAGMA user_version = \(version)", in: copy) }
        return try Data(contentsOf: copy)
    }

    private func mappingDatabase() throws -> Data {
        try database("\(UUID().uuidString).db", """
            CREATE TABLE custom (_id INTEGER PRIMARY KEY AUTOINCREMENT, code TEXT, code3r TEXT, word TEXT,
                                 related TEXT, score INTEGER, basescore INTEGER);
            CREATE TABLE im (_id INTEGER PRIMARY KEY AUTOINCREMENT, code TEXT, title TEXT, desc TEXT,
                             keyboard TEXT, disable BOOLEAN, selkey TEXT, endkey TEXT, spacestyle TEXT);
            INSERT INTO custom (code, word, score, basescore) VALUES ('abc', '新', 0, 1);
            INSERT INTO im (code, title, desc) VALUES ('custom', 'name', '新表');
            """)
    }

    private func relatedDatabase(columns: String, _ insert: String = "") throws -> Data {
        try database("\(UUID().uuidString).db", """
            CREATE TABLE related (_id INTEGER PRIMARY KEY AUTOINCREMENT, pword TEXT, cword TEXT, \(columns));
            \(insert)
            """)
    }

    private func database(_ name: String, _ sql: String) throws -> Data {
        let url = root.appendingPathComponent(name)
        let queue = try DatabaseQueue(path: url.path)
        try queue.write { try $0.execute(sql: sql) }
        try queue.close()
        return try Data(contentsOf: url)
    }

    private func execute(_ sql: String, in url: URL) throws {
        // The first start of LIME 7 can write into the same file.
        var configuration = Configuration()
        configuration.busyMode = .timeout(10)
        let queue = try DatabaseQueue(path: url.path, configuration: configuration)
        try queue.write { try $0.execute(sql: sql) }
        try queue.close()
    }

    /// As a build without the language model, for a test that needs the supplied rows of `related`, or that has two servers for one file. In
    /// the app there is only one, and its first start is not in the way of its own work.
    private func useNoModel() throws {
        let old = SuppliedDatabase.url
        SuppliedDatabase.url = shipped
        modelAfterOldLime = shipped
        addTeardownBlock { SuppliedDatabase.url = old }
    }

    private var modelAfterOldLime: URL?

    /// Without the model until the next `restoreForeignDatabaseAsOldLime`
    private func useNoModelInOldLime() throws {
        let model = SuppliedDatabase.url
        try useNoModel()
        modelAfterOldLime = model
    }

    /// SQLite closes the file as the last step, after it has given back every lock.
    private func isOpen(_ url: URL) -> Bool {
        guard let path = realpath(url.path, nil) else { return false }
        defer { free(path) }
        var name = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        return (0..<min(getdtablesize(), 10_240)).contains { fcntl($0, F_GETPATH, &name) != -1 && strcmp(name, path) == 0 }
    }

    /// Reads the file itself, so a lost lime.db cannot hide behind an open connection.
    private func strings(_ sql: String, in url: URL) throws -> [String] {
        guard FileManager.default.fileExists(atPath: url.path) else { return ["no file \(url.lastPathComponent)"] }
        // SQLite locks the file for a moment while LIME closes its last connection.
        var configuration = Configuration()
        configuration.busyMode = .timeout(4)
        let queue = try DatabaseQueue(path: url.path, configuration: configuration)
        defer { try? queue.close() }
        return try queue.read { try String.fetchAll($0, sql: sql) }
    }

    private func tableRows(_ url: URL) throws -> [String] {
        try strings("SELECT code || '|' || word || '|' || score FROM custom ORDER BY code, _id", in: url)
    }

    private func ngramRows(_ url: URL) throws -> [String] {
        try strings("SELECT word || '|' || userscore FROM ngram WHERE context = '' ORDER BY word", in: url)
    }

    private func relatedRows(_ url: URL) throws -> [String] {
        try strings("SELECT pword || coalesce(cword, '') || '|' || score FROM related", in: url).sorted()
    }

    private func file(_ name: String, _ content: Data) throws -> URL {
        let url = root.appendingPathComponent(name)
        try Data(content).write(to: url)
        return url
    }

    /// Entries are stored without compression, so that a changed byte is only a wrong checksum.
    private func zip(_ name: String, _ entries: [(String, Data)]) throws -> URL {
        let url = root.appendingPathComponent(name)
        let archive = try Archive(url: url, accessMode: .create)
        for (path, content) in entries {
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(content.count),
                                 compressionMethod: .none) { position, size in
                content.subdata(in: Int(position)..<Int(position) + size)
            }
        }
        return url
    }

    private func flipByteInFirstEntry(of zip: URL, entry: String, offset: Int) throws {
        var data = try Data(contentsOf: zip)
        data[30 + entry.utf8.count + offset] ^= 0x55
        try data.write(to: zip)
    }

    private func noise(_ count: Int) -> Data {
        var value: UInt32 = 1
        return Data((0..<count).map { _ in
            value = value &* 1_664_525 &+ 1_013_904_223
            return UInt8(truncatingIfNeeded: value >> 16)
        })
    }

    private func withFileSizeLimit(_ bytes: UInt64, _ body: () throws -> Void) throws {
        var old = rlimit()
        XCTAssertEqual(getrlimit(RLIMIT_FSIZE, &old), 0)
        let oldHandler = signal(SIGXFSZ, SIG_IGN)
        var limited = old
        limited.rlim_cur = rlim_t(bytes)
        XCTAssertEqual(setrlimit(RLIMIT_FSIZE, &limited), 0)
        defer {
            setrlimit(RLIMIT_FSIZE, &old)
            signal(SIGXFSZ, oldHandler)
        }
        try body()
    }
}

// MARK: - Who has a file open

/// Looks at each replacement of a database if this process has the old file open.
private final class OpenFileCheck: @unchecked Sendable {
    private let lock = NSLock(), rename = LimeIME.DatabaseFile.rename
    private var found: [String] = [], count = 0

    var open: [String] { lock.withLock { found } }
    var replacements: Int { lock.withLock { count } }

    init() {
        LimeIME.DatabaseFile.rename = { [self] from, to in
            var old = stat()
            if stat(to, &old) == 0 {
                let users = (0..<getdtablesize()).filter { descriptor in
                    var file = stat()
                    return fstat(descriptor, &file) == 0 && file.st_ino == old.st_ino && file.st_dev == old.st_dev
                }
                lock.withLock {
                    count += 1
                    if !users.isEmpty { found.append("\(URL(fileURLWithPath: to).pathComponents.suffix(2).joined(separator: "/")): \(users.count)") }
                }
            }
            return rename(from, to)
        }
    }

    func end() { LimeIME.DatabaseFile.rename = rename }
}

// MARK: - A move that fails

/// Lets the last step, the rename to one file, fail as if the disk were full.
private enum FailingMove {
    static func whileMoving<T>(to url: URL, _ body: () async -> T) async -> T {
        let rename = LimeIME.DatabaseFile.rename
        let target = url.standardizedFileURL.path
        var failed = false
        LimeIME.DatabaseFile.rename = { from, to in
            guard URL(fileURLWithPath: to).standardizedFileURL.path == target else { return rename(from, to) }
            failed = true
            errno = ENOSPC
            return -1
        }
        defer { LimeIME.DatabaseFile.rename = rename }
        let result = await body()
        XCTAssertTrue(failed, "the test must reach the rename")
        return result
    }
}
