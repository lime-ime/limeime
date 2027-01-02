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

import Foundation
import GRDB
import ZIPFoundation

extension Notification.Name {
    static let limeColdDatabaseAccessResumed = Notification.Name(
        "org.limeime.coldDatabaseAccessResumed")
}

// MARK: - DatabaseHost

/// What the data layer needs from the program around it. The iPhone has two programs and two files; the Mac has one of each.
protocol DatabaseHost {
    /// The folder of the lime.db that this program writes.
    var databaseDirectory: URL { get }
    /// This program is the keyboard, which has its own file.
    var isKeyboard: Bool { get }
    /// A change must also reach a second file, for a keyboard in another process.
    var keepsKeyboardCopy: Bool { get }
    /// The preferences that the data layer reads and writes.
    var preferenceSuite: String { get }
    /// The lime.db that comes with LIME, or nil.
    var suppliedDatabase: URL? { get }
    /// The preferences of a backup, as preferences/lime_prefs.json.
    func preferenceManifest(from defaults: UserDefaults) throws -> Data
    /// False: the data are not such a manifest.
    func restorePreferenceManifest(_ data: Data, into defaults: UserDefaults) throws -> Bool
    /// Runs work that goes on if the user leaves. `expired` true: the system takes the time back.
    func runInBackground(_ reason: String, _ work: @escaping (_ expired: Bool) -> Void)
    /// The file that a backup takes: `live` itself, or a complete copy of it in a new folder.
    func backupSource(of live: URL) throws -> URL
}

extension DatabaseHost {
    /// The iPhone zips lime.db with its journal, after it closed its connection.
    func backupSource(of live: URL) throws -> URL { live }
}

#if os(iOS)
struct PhoneDatabaseHost: DatabaseHost {
    var databaseDirectory: URL {
        let url = SyncDatabaseLocator.liveDatabaseDirectory()
        if SyncDatabaseLocator.appGroupDirectory() == nil, !isKeyboard {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            print("[DBServer] App Group unavailable; using persistent fallback database directory: \(url.path)")
        }
        return url
    }

    var isKeyboard: Bool { SyncDatabaseLocator.isKeyboardExtension() }

    var keepsKeyboardCopy: Bool { true }

    var preferenceSuite: String { AppIdentity.group }

    var suppliedDatabase: URL? { SuppliedDatabase.appBundle.url(forResource: "lime", withExtension: "db") }

    func preferenceManifest(from defaults: UserDefaults) throws -> Data {
        try PreferenceBackupAdapter.exportManifestData(defaults: defaults, sourcePlatform: "ios")
    }

    func restorePreferenceManifest(_ data: Data, into defaults: UserDefaults) throws -> Bool {
        try PreferenceBackupAdapter.restoreManifestData(data, defaults: defaults)
    }

    func runInBackground(_ reason: String, _ work: @escaping (Bool) -> Void) {
        ProcessInfo.processInfo.performExpiringActivity(withReason: reason, using: work)
    }
}
#endif

enum DatabaseHosting {
#if os(iOS)
    static let current: DatabaseHost = PhoneDatabaseHost()
#else
    static let current: DatabaseHost = MacDatabaseHost()
#endif
}

// MARK: - SharedDatabase
// Process-local owner for the live LimeDB handle. This mirrors Android's static
// LimeDB.db shape: DBServer and SearchServer are different facades, but the open
// SQLite connection belongs to one neutral owner per process.
final class SharedDatabase {
    static let shared = SharedDatabase()

    private static let databaseName = "lime.db"
    /// Only the tests have one.
    let dataDirOverride: URL?
    /// The keyboard's live DB is HOT: every learning write must journal to `learn_outbox`
    /// in the same transaction (§3.1/§4.1), so the keyboard role opens LimeDB with
    /// `tracksHotLearning`. The app's live DB is COLD and must NOT create/journal the
    /// outbox. Derived from the bundle; injectable so tests can exercise the keyboard
    /// role through this production open path.
    let tracksHotLearning: Bool
    private var cachedDatasource: LimeDB?
    /// Closed for a new one. Its learned words that wait go to that one.
    private var replaced: LimeDB?
    // st_ino the cached datasource is bound to, recorded at open. If another process
    // replaces lime.db (full-replace = move → new inode), this lets a warm process
    // notice its handle points at the old, now-unlinked inode (#86, cross-process).
    // ponytail: plain var, advisory only — a torn/stale read at worst costs one extra
    // (harmless) reopen; correctness comes from reopenFromDisk rebinding to the file.
    private var openedInode: Int?
    /// Why the database stays closed after the restore of a wrong file.
    private var repairError: Error?
    /// The check for damage runs once, because it reads the whole file.
    private var isChecked = false
    private let lock = NSLock()
    /// Only one publication at a time. Whoever needs more than one lock takes this one first.
    private let publicationLock = NSRecursiveLock()
    private let bootstrapLock = NSLock()
    /// Its own lock, because `lock` can be held while the database opens, and the main thread reads this number.
    private let contentLock = NSLock()
    private var contentChanges = 0

    init(dataDirOverride: URL? = nil, datasource: LimeDB? = nil,
         tracksHotLearning: Bool = DatabaseHosting.current.isKeyboard) {
        self.dataDirOverride = dataDirOverride
        self.cachedDatasource = datasource
        self.tracksHotLearning = tracksHotLearning
    }

    /// The single LimeDB constructor for live-datasource opens (initial, reopen, and
    /// backup/restore rebinds) — the role flag must never be dropped on any of them.
    func makeLimeDB(path: String) throws -> LimeDB {
        try LimeDB(path: path, tracksHotLearning: tracksHotLearning)
    }

    var dataDirURL: URL {
        if let dataDirOverride { return dataDirOverride }
        let url = DatabaseHosting.current.databaseDirectory
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func current() -> LimeDB? {
        lock.lock()
        defer { lock.unlock() }
        if cachedDatasource == nil {
            cachedDatasource = openDatasource()
            handOver()
        }
        return cachedDatasource
    }

#if DEBUG
    var hasCachedDatasource: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cachedDatasource != nil
    }
#endif

    func withLiveAccess<T>(_ operation: (LimeDB) throws -> T) throws -> T {
        guard let datasource = current() else {
            throw unavailableError
        }
        return try datasource.whileFileStays { try operation(datasource) }
    }

    private static func inode(of url: URL) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.systemFileNumber] as? Int
    }

    /// Only one thread at a time may publish the database or replace it. Two at once disturb each other: iOS ends a
    /// read with "disk I/O error" if the file is replaced, and the older copy could be put in place last.
    /// A keyboard can have several controllers alive, each with its own queue. They wait here for each other, never
    /// on the main thread. It is no file lock, because iOS ends a keyboard that is suspended while it holds one.
    func alone<T>(_ operation: () throws -> T) rethrows -> T {
        publicationLock.lock()
        defer { publicationLock.unlock() }
        return try operation()
    }

    /// Like `withLiveAccess`. The database is looked up only after the wait, because a restore can replace it.
    func withPublication<T>(_ operation: (LimeDB) throws -> T) throws -> T {
        try alone { try withLiveAccess(operation) }
    }

    var unavailableError: Error {
        lock.lock()
        defer { lock.unlock() }
        return repairError ?? DBServerError.datasourceUnavailable
    }

    /// The database, without one more try to repair it.
    func currentWithoutRepair() -> LimeDB? {
        lock.lock()
        let isClosed = cachedDatasource == nil && repairError != nil
        lock.unlock()
        return isClosed ? nil : current()
    }

    func setCurrent(_ datasource: LimeDB?) {
        lock.lock()
        cachedDatasource = datasource
        handOver()
        lock.unlock()
    }

    /// Only with `lock`. It does not wait.
    private func handOver() {
        guard let old = replaced, let new = cachedDatasource, old !== new else { return }
        old.moveLdWords(to: new)
        replaced = nil
    }

    func closeCurrentForReplacement() {
        lock.lock()
        let datasource = cachedDatasource
        if let datasource { replaced = datasource }
        lock.unlock()
        do {
            try datasource?.closeForReplacement()
        } catch {
            print("[DBServer] closeDatabase() failed: \(error)")
        }
    }

    func reopenFromDisk() {
        closeCurrentForReplacement()
        setCurrent(nil)
        setCurrent(openDatasource())
        contentChanged()
    }

    /// Goes up when the database has new content. So every controller sees a takeover that another one made.
    var contentNumber: Int {
        contentLock.lock()
        defer { contentLock.unlock() }
        return contentChanges
    }

    func contentChanged() {
        contentLock.lock()
        contentChanges += 1
        contentLock.unlock()
    }

    func copyBundledDatabase(to destinationURL: URL) throws {
        guard let sourceURL = SuppliedDatabase.url else { throw DBServerError.bundledDatabaseMissing }
        try FileManager.default.createDirectory(at: destinationURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let copy = URL(fileURLWithPath: destinationURL.path + ".default_tmp.\(UUID().uuidString)")
        DatabaseFile.discard(copy)
        defer { DatabaseFile.discard(copy) }
        try FileManager.default.copyItem(at: sourceURL, to: copy)
        try DatabaseFile.replace(destinationURL, with: copy)
    }

    func ensureDatabaseFile() throws -> URL {
        // Two controllers can start at the same time. The second must not replace the file that the first has open.
        bootstrapLock.lock()
        defer { bootstrapLock.unlock() }
        let directoryURL = dataDirURL
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let dbURL = directoryURL.appendingPathComponent(Self.databaseName)
        guard !FileManager.default.fileExists(atPath: dbURL.path) else { return dbURL }

        if dataDirOverride == nil,
           DatabaseHosting.current.isKeyboard,
           let bundledURL = SuppliedDatabase.url {
            let legacyURL = SyncDatabaseLocator.appGroupDirectory()?
                .appendingPathComponent(Self.databaseName)
            _ = try SyncDatabaseBootstrap.ensureKeyboardHotDatabase(
                hotDatabaseURL: dbURL,
                legacyDatabaseURL: legacyURL,
                bundledDefaultURL: bundledURL)
        } else {
            try copyBundledDatabase(to: dbURL)
        }
        return dbURL
    }

    private func openDatasource() -> LimeDB? {
        let dbURL: URL
#if os(iOS)
        var recovered = false
#endif
        do {
            dbURL = try ensureDatabaseFile()
#if os(iOS)
            recovered = try recoverIfDamaged(dbURL)
#endif
            // If this fails, the database stays closed, because LIME would publish it. The next call tries again.
            do {
                try DatabaseFile.undoForeignRestore(dbURL)
                repairError = nil
            } catch {
                repairError = DBServerError.forRepair(error)
                throw error
            }
        } catch {
            print("[DBServer] openDatasource: database bootstrap failed: \(error)")
            return nil
        }
        // Before opening. If another process replaces the file now, the number is the old one, and LIME opens it again.
        let number = try? DatabaseFile.fileNumber(dbURL.path)
        guard let db = try? makeLimeDB(path: dbURL.path) else { return nil }
        if let bundledURL = SuppliedDatabase.url {
            db.repairKeyboardCatalogIfNeeded(from: bundledURL)
        }
        openedInode = number ?? nil
#if os(iOS)
        if recovered {
            db.checkAndUpdateRelatedTable()
            db.createMissingCodeIndexes()
        }
#endif
        return db
    }

#if os(iOS)
    /// A damaged lime.db of the app is set aside. The newest safety copy that passes the check takes its place, else the
    /// supplied database. True if the file is another one now.
    private func recoverIfDamaged(_ live: URL) throws -> Bool {
        guard !tracksHotLearning, !isChecked else { return false }
        let size = (try FileManager.default.attributesOfItem(atPath: live.path))[.size] as? Int
        // A busy file or another error of the moment throws here. The next open checks again.
        guard try size == 0 || DatabaseFile.isDamaged(live) else {
            isChecked = true
            return false
        }
        let lock = try KeyboardFlushLock.shared(baseURL: live.deletingLastPathComponent())
        guard try lock.lock(timeout: 5) else { throw DBServerError.databaseBusy }
        defer { try? lock.unlock() }

        let temporary = URL(fileURLWithPath: live.path + ".restore_tmp_recover")
        defer { DatabaseFile.discard(temporary) }
        var used: URL?
        for copy in SafetyBackup.list(of: live).reversed() where used == nil {
            DatabaseFile.discard(temporary)
            do {
                let archive = try Archive(url: copy, accessMode: .read)
                guard let entry = archive.first(where: {
                    $0.type == .file && (DBServer.backupEntryName($0.path) as NSString).lastPathComponent == Self.databaseName
                }) else { throw DBServerError.missingDatabaseInRestoreArchive }
                try archive.extractChecked(entry, to: temporary)
                try DatabaseFile.checkBackup(temporary)
                try makeLimeDB(path: temporary.path).closeForReplacement()
                used = copy
            } catch {
                NSLog("DBServer: a safety copy cannot be used: \(error)")
            }
        }
        if used == nil {
            DatabaseFile.discard(temporary)
            try copyBundledDatabase(to: temporary)
        }
        // A new epoch: the keyboard takes over the whole database.
        _ = try SyncMetaStore(databaseURL: temporary).replaceEpochUUID()
        try DatabaseFile.putAside(live)
        // What waits in the keyboard from before has no effect, as after a restore.
        do { try LearnedRows.restored(temporary, live: live) } catch { NSLog("DBServer: \(error)") }
        try DatabaseFile.replace(live, with: temporary)
        FirstStart.endPause(live: live)
        let folder = live.deletingLastPathComponent()
        try? Data(SafetyBackup.recoveryNotice(copy: used).utf8).write(to: DatabaseFile.recoveryNotice(folder))
        try? Data().write(to: DatabaseFile.unpublishedRecovery(folder))
        isChecked = true
        return true
    }
#endif

    /// True when lime.db on disk is a different inode than the one the cached datasource
    /// was opened against — i.e. another process ran a full-replace (move) while we stayed
    /// warm, so our handle now reads the old, unlinked file (#86, cross-process). Callers
    /// should reopenFromDisk() to rebind. Returns false when we never opened, or when the
    /// file is missing/unstattable (nothing safe to conclude).
    func fileReplacedSinceOpen() -> Bool {
        guard let opened = openedInode else { return false }
        let path = dataDirURL.appendingPathComponent(Self.databaseName).path
        guard let current = (try? FileManager.default.attributesOfItem(atPath: path))?[.systemFileNumber] as? Int
        else { return false }
        return current != opened
    }
}

// MARK: - DBServer
// Port of DBServer.java — thin orchestration layer between callers and LimeDB.
// Singleton. No Android Context, Uri, or SharedPreferences.

final class DBServer {

    struct KeyboardRuntimeContext {
        let searchServer: SearchServer
        let activatedIMs: [ImConfig]
        let initialIM: String
        let capabilities: (hasNumber: Bool, hasSymbol: Bool)
    }

    // MARK: - Singleton
    static let shared = DBServer(database: .shared)
    private let database: SharedDatabase
    /// Holds the type of 注音. Tests set their own.
    var preferences = LIMEPreferenceManager.shared
    /// The default database of this LIME, with the present related words. Tests set their own.
    var defaultDatabaseURL = SuppliedDatabase.url

    // Internal (not private) so @testable import LimeIME tests can construct fresh
    // instances for isolation. Production code should use DBServer.shared.
    internal init() {
        self.database = SharedDatabase()
    }

    private init(database: SharedDatabase) {
        self.database = database
        // Before anything else, so that no copy is in use.
        if DatabaseHosting.current.isKeyboard {
            DatabaseFile.deleteOldCopiesOfKeyboard(hot: database.dataDirURL,
                                                   appGroup: SyncDatabaseLocator.appGroupDirectory())
        } else {
            DatabaseFile.deleteOldCopiesOfApp(appGroup: database.dataDirURL,
                                              temporary: FileManager.default.temporaryDirectory)
        }
        schedulePendingEditorPublicationRecovery()
    }

    /// Test hook: inject a pre-opened LimeDB so tests can use isolated temp databases
    /// without touching the shared App Group container. Do not use in production code.
    init(_testDatasource: LimeDB) {
        let dataDirURL = URL(fileURLWithPath: _testDatasource.dbPath()).deletingLastPathComponent()
        self.database = SharedDatabase(dataDirOverride: dataDirURL, datasource: _testDatasource)
    }

    /// Test hook: use an isolated database directory while exercising DBServer's
    /// own open/reopen path. `tracksHotLearning: true` simulates the keyboard role
    /// (production derives it from the bundle) through the production open path.
    init(_testDatabaseDirectory dataDirURL: URL, tracksHotLearning: Bool = false) {
        self.database = SharedDatabase(dataDirOverride: dataDirURL,
                                       tracksHotLearning: tracksHotLearning)
    }

    private func schedulePendingEditorPublicationRecovery() {
        guard !DatabaseHosting.current.isKeyboard else { return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            self.datasource?.createMissingCodeIndexes()
            do {
                try self.publishPendingEditorChanges()
                // LIME may have been stopped after the snapshot and before the list of input methods.
                self.publishImJson()
            } catch {
                NSLog("DBServer pending editor publication recovery failed: \(error)")
            }
        }
    }

    // MARK: - Constants
    private static let appGroupID      = LIMEPreferenceManager.suiteName
    static let databaseName            = "lime.db"
    static let databaseJournal         = "lime.db-journal"
    static let sharedPrefsBackupName   = "shared_prefs.bak"
    static let preferenceManifestPath  = PreferenceBackupAdapter.manifestPath
    static let databaseBackupName      = "backup.zip"
    static let databaseExt             = ".db"
    static let dbTableRelated          = "related"
    static let bufferSize4KB: Int      = 4096
    static let databaseGenerationKey   = "lime_db_generation"

    // MARK: - Security limits (zip bomb guard)
    /// Maximum cumulative uncompressed size of any archive we extract (500 MB).
    private static let maxExtractTotalBytes: UInt64 = 500 * 1024 * 1024
    /// Maximum number of entries in any archive we extract.
    private static let maxExtractEntries: Int = 10_000
    /// Maximum compression ratio per entry (uncompressed / compressed).
    private static let maxCompressionRatio: Double = 100.0
    /// Maximum byte size of a plist we'll deserialize from user input.
    private static let maxPlistBytes: Int = 1 * 1024 * 1024

    // MARK: - UserDefaults restore allowlist (SEC fix)
    /// Keys that are allowed to be written back from a restored plist backup.
    /// Anything else is silently dropped to prevent tampering with license flags,
    /// server URLs, feature toggles, etc. Add new preference keys here only after
    /// explicit security review.
    private static let restoreAllowedKeys: Set<String> = [
        "phonetic_keyboard_type",
        "smart_chinese_input",
        "keyboard_theme",
        "related_phrase",
        "sort_suggestions",
        "soft_keyboard_show_popup",
        "phonetic_associate_phrase",
        "haptic_feedback",
        "double_space_period",
        "last_im_code",
        "keyboard_height_portrait",
        "keyboard_height_landscape",
        "current_im",
        "select_keyboard_type"
    ]

    // MARK: - Data Directory
    /// App Group container URL (mirrors Android's ContextCompat.getDataDir()).
    private var dataDirURL: URL {
        database.dataDirURL
    }

    // MARK: - LimeDB accessor
    // DBServer uses the process-local SharedDatabase owner instead of owning LimeDB directly.
    private var datasource: LimeDB? {
        get {
            database.current()
        }
        set {
            database.setCurrent(newValue)
        }
    }

    // §1.5: source for the three `im`-table reads (getImConfig / getImConfigList /
    // getAllImConfigs). On the keyboard it is the `im.json` reader — a plain App-Group file
    // read, no cold-DB open (FA-off-safe); the app reads cold's `im` table directly through
    // the concrete datasource. The reader is a stable instance so its parse-cache persists;
    // it reloads on the file's mtime/size change (an app-side edit republishes im.json).
    private var _imJsonReader: ImJsonLimeDB?
    /// Test hook: inject the `im.json` reader so tests can exercise the keyboard read path
    /// (production derives it from `SyncDatabaseLocator`). Do not use in production.
    var _testImConfigReader: (any ImConfigReading)?
    private var imConfigSource: (any ImConfigReading)? {
        if let injected = _testImConfigReader { return injected }
        guard DatabaseHosting.current.isKeyboard,
              let base = SyncDatabaseLocator.appGroupDirectory() else {
            return datasource
        }
        if _imJsonReader == nil {
            let database = self.database
            _imJsonReader = ImJsonLimeDB(imJsonURL: SyncPaths.imJSON(base),
                                         fallback: { database.current() })
        }
        return _imJsonReader
    }

    // MARK: - Private helper: close / reopen database around backup-restore critical sections.
    private func closeDatabase() {
        database.closeCurrentForReplacement()
    }

    /// Discards the current `datasource` and rebuilds a fresh `LimeDB` against the
    /// on-disk `lime.db`. Required in the keyboard extension after a Settings-app
    /// restore (#86): the restore happens in the Settings process, replacing the
    /// shared `lime.db` file on disk, but the keyboard extension's own
    /// `DBServer.shared.datasource` still holds a GRDB `DatabaseQueue` bound to the
    /// old (now-swapped/deleted) inode, so every read returns zero rows → zero IMs.
    /// Closing + reopening rebinds the queue to the restored file. Mirrors the
    /// inline rebuild already used inside `backupDatabase` / `restoreDatabase`.
    func reopenDatabaseFromDisk() {
        database.alone { database.reopenFromDisk() }
    }

    /// Opens the database again if another process has replaced it.
    func reopenIfReplaced() {
        database.alone {
            if database.fileReplacedSinceOpen() { database.reopenFromDisk() }
        }
    }

    /// See `SharedDatabase.alone`.
    func alone<T>(_ operation: () throws -> T) rethrows -> T {
        try database.alone(operation)
    }

    /// See `SharedDatabase.contentNumber`.
    var contentNumber: Int { database.contentNumber }

    func contentChanged() { database.contentChanged() }

    /// #86 cross-process: true when another process replaced lime.db (full-replace = move)
    /// while this process stayed warm, leaving our datasource bound to the old inode.
    func hotFileReplacedSinceOpen() -> Bool {
        database.fileReplacedSinceOpen()
    }

    /// Nobody in this process replaces the file during the work. Without an open database, the work does not run.
    func whileFileStays(_ work: () -> Void) { try? database.withLiveAccess { _ in work() } }

    /// Changes when the connection could not be opened again and a new one is in its place. A `SearchServer` keeps the old one.
    var connectionID: ObjectIdentifier? { datasource.map(ObjectIdentifier.init) }

#if DEBUG
    var _testHasOpenColdDatasource: Bool { database.hasCachedDatasource }
#endif

    func replaceDatabaseFromSnapshot(_ snapshotURL: URL) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: snapshotURL.path) else {
            throw DBServerError.fileNotFound(snapshotURL.path)
        }
        let dbURL = dataDirURL.appendingPathComponent(Self.databaseName)
        let tempURL = dataDirURL.appendingPathComponent(Self.databaseName + ".sync_tmp.\(UUID().uuidString)")

        try fm.createDirectory(at: dataDirURL, withIntermediateDirectories: true)
        DatabaseFile.discard(tempURL)
        defer { DatabaseFile.discard(tempURL) }
        try fm.copyItem(at: snapshotURL, to: tempURL)
        try DatabaseFile.checkIntact(tempURL)
        try replaceLiveDatabase(dbURL, with: tempURL, isOtherData: true)
    }

    /// The first damaged file stays beside it, because it may have words that are nowhere else.
    func replaceDamagedDatabase(_ dbURL: URL, with newFile: URL) throws {
        try DatabaseFile.keepDamaged(dbURL)
        try replaceLiveDatabase(dbURL, with: newFile, isOtherData: false)
    }

    /// Replaces the live database and opens the new one. If it fails, the old one is open again.
    /// - Parameter isOtherData: the words that the user typed last do not belong to the new database
    private func replaceLiveDatabase(_ dbURL: URL, with newFile: URL, isOtherData: Bool) throws {
        try database.alone { try replaceLiveDatabaseAlone(dbURL, with: newFile, isOtherData: isOtherData) }
    }

    private func replaceLiveDatabaseAlone(_ dbURL: URL, with newFile: URL, isOtherData: Bool) throws {
        if database.tracksHotLearning { try LearnedRows.startAgain(in: newFile) } else { try LearnedRows.restored(newFile, live: dbURL) }
        let oldDatasource = database.currentWithoutRepair()
        oldDatasource?.holdDBConnection()
        closeDatabase()
        // The closed connection stays in its place until then, so that nobody opens the old file again.
        defer {
            // First, because opening waits for the end of the hold.
            oldDatasource?.unHoldDBConnection()
            reopenDatabaseFromDisk()
        }
        try DatabaseFile.replace(dbURL, with: newFile)
        FirstStart.endPause(live: dbURL)
        if isOtherData { oldDatasource?.forgetLdPhrases() }
    }

    // MARK: - LIME 7

    private static let firstStartQueue = DispatchQueue(label: "org.limeime.first-start", qos: .utility)

    /// Brings the database of this process to LIME 7 if this is necessary. Not on the main thread. LIME works during it. If it throws, the
    /// next call does the rest.
    ///
    /// Returns true if it reached the end. The app must then publish the database. The keyboard must load its settings again.
    func runFirstStart(stop: FirstStart.Stop = FirstStart.Stop(), step: (String) throws -> Void = { _ in }) throws -> Bool {
        guard SuppliedDatabase.hasModel, LimeCore.hasUsableSQLite else { return false }
        let live = dataDirURL.appendingPathComponent(Self.databaseName)
        // Two keyboards can run at the same time, in two apps.
        let running = database.tracksHotLearning
            ? try ProcessLock(dataDirURL.appendingPathComponent("first_start.lock")) : nil
        guard running?.take() ?? Self.appFirstStart.try() else { return false }
        defer { if let running { running.unlock() } else { Self.appFirstStart.unlock() } }
        // It merges the learned words, so no takeover, flush or restore may run at the same time.
        return try database.withPublication { datasource in
            guard try datasource.needsFirstStart() else { return false }
            let isDone = try FirstStart.run(live: live, stop: stop, step: step)
            datasource.resetCache()
            if isDone {
                datasource.finishLdWriting()
                database.contentChanged() // Another controller must load its settings again too.
            }
            return isDone
        }
    }

    /// lime-core refused this database less than a day ago. Then LIME does not try it again by itself.
    var isFirstStartPaused: Bool { FirstStart.isPaused(live: dataDirURL.appendingPathComponent(Self.databaseName)) }

    /// Only the app has its database in the app group. iOS ends an app that sleeps with a lock on a file there, so the app also
    /// has no `ProcessLock` for the first start.
    private static let appFirstStart = NSLock()

    /// Not empty while a first start that `startFirstStart` asked for can still run. Tests wait for it before they delete or
    /// replace the files of a database.
    static let askedFirstStarts = DispatchGroup()

    /// In `askedFirstStarts` until iOS releases the work, which it can call two times or only to say that there is no time.
    private final class AskedFirstStart {
        init() { DBServer.askedFirstStarts.enter() }
        deinit { DBServer.askedFirstStarts.leave() }
    }

    /// For the app, each time the user comes to it, and after each restore and import. iOS gives it some time if the user
    /// leaves the app. After that it stops, and it starts again when the user comes back.
    func startFirstStart() {
        guard SuppliedDatabase.hasModel, !database.tracksHotLearning else { return }
        let stop = FirstStart.Stop(), asked = AskedFirstStart()
        DatabaseHosting.current.runInBackground("first start of LIME 7") { [weak self] expired in
            _ = asked
            guard !expired else { return stop.set() }
            guard let self else { return }
            Self.firstStartQueue.sync {
                do {
                    try self.database.withLiveAccess { $0.forgetWaitingTables() } // After a removal that did not finish.
                    guard !self.isFirstStartPaused else { return }
                    if try self.runFirstStart(stop: stop) { try self.publishLearnedRows() }
                } catch {
                    NSLog("DBServer: the first start is not possible now: \(error)")
                }
            }
        }
    }

    /// Also if no table changed: the keyboard takes the learned rows from this copy.
    private func publishLearnedRows() throws {
        guard DatabaseHosting.current.keepsKeyboardCopy else { return }
        try database.withPublication { datasource in
            let liveURL = URL(fileURLWithPath: datasource.dbPath()), folder = liveURL.deletingLastPathComponent()
            _ = try applyEditorFenceBaselineIfNeeded(liveURL: liveURL)
            try ColdPublisher(liveColdDatabaseURL: liveURL, appGroupBaseURL: folder).publish()
            removeObsoleteEditorArtifactsAfterMarkedPublication(baseURL: folder)
            publishImJson(from: datasource, liveURL: liveURL)
        }
    }

    func markTableChangedAndPublish(_ table: String) throws {
        guard !table.isEmpty, DatabaseHosting.current.keepsKeyboardCopy else { return }
        try database.withPublication { datasource in
            let liveURL = URL(fileURLWithPath: datasource.dbPath())
            _ = try applyEditorFenceBaselineIfNeeded(liveURL: liveURL)
            let connection = try SyncDatabaseConnection(databaseURL: liveURL)
            try connection.write { try Self.markTableReplaced(table, in: $0) }
            try ColdPublisher(liveColdDatabaseURL: liveURL,
                              appGroupBaseURL: liveURL.deletingLastPathComponent()).publish()
            removeObsoleteEditorArtifactsAfterMarkedPublication(baseURL: liveURL.deletingLastPathComponent())
            publishImJson(from: datasource, liveURL: liveURL)
        }
    }

    /// The next publication tells the keyboard to take the whole table. Learning that waits in the keyboard stays.
    static func markTableReplaced(_ table: String, in db: Database) throws {
        try ensureColdIntentTables(in: db)
        let revision = (try revision(for: table, in: db)) + 1
        try upsertMeta("rev:\(table)", value: String(revision), in: db)
        guard try editorManagedTables(in: db).contains(table) else { return }
        try db.execute(sql: """
            INSERT INTO editor_table_fence(tbl, action, revision)
            VALUES (?, 'replace', ?)
            ON CONFLICT(tbl) DO UPDATE SET
                action = excluded.action,
                revision = excluded.revision
            """, arguments: [table, revision])
        try db.execute(sql: "DELETE FROM editor_fence WHERE tbl = ? AND revision <= ?",
                       arguments: [table, revision])
    }

    /// Not on the main thread. A changed row or pair moves its uses (`lime_learning_move`), and an older copy could bring the old ones back to the keyboard. So the
    /// new copy comes directly after it. The other changes wait until the user leaves the page.
    @discardableResult
    func performEditorMutation(_ mutation: EditorMutation) throws -> EditorMutationResult {
        let result = try database.withLiveAccess { datasource in
            try datasource.performEditorMutation(mutation)
        }
        switch mutation {
        case .updateMapping, .updateRelated:
            guard result.affectedRows > 0, !database.tracksHotLearning else { break }
            do {
                try publishPendingEditorChanges()
            } catch {
                NSLog("DBServer: the copy after a changed record waits for the next one: \(error)") // The change itself is saved.
            }
        case .addMapping, .deleteMapping, .addRelated, .deleteRelated, .clearTable: break
        }
        return result
    }

    func performTableLifecycleMutation(_ mutation: TableLifecycleMutation) throws {
        // A first start writes this database too. On a slow phone, longer than this change would wait for it.
        Self.appFirstStart.lock()
        do {
            defer { Self.appFirstStart.unlock() } // Before the publication: a first start takes the two in this order.
            try database.withLiveAccess { datasource in
                let type = preferences.phoneticKeyboardType
                try datasource.performTableLifecycleMutation(mutation, phoneticType: type)
                if case let .replaceFromStaging(table, file, nil, _, _) = mutation {
                    try SuppliedInputTables.copy(from: file, table: table, into: datasource.dbPath())
                }
                if case .replaceFromStaging("phonetic", _, _, _, _) = mutation {
                    let layout = datasource.getImConfigList("phonetic", "keyboard").first?.keyboard
                    let read = LimeDB.phoneticType(type, forImportedLayout: layout)
                    if read != type { preferences.phoneticKeyboardType = read }
                }
            }
        }
        if mutation.publishImmediately {
            try publishPendingEditorChanges()
        }
    }

    func publishPendingEditorChanges() throws {
        defer { startFirstStart() }
        guard DatabaseHosting.current.keepsKeyboardCopy else { return }
        try database.withPublication { datasource in
            let liveURL = URL(fileURLWithPath: datasource.dbPath())
            guard try applyEditorFenceBaselineIfNeeded(liveURL: liveURL) || datasource.hasPendingEditorChanges() else { return }
            try ColdPublisher(liveColdDatabaseURL: liveURL,
                              appGroupBaseURL: liveURL.deletingLastPathComponent()).publish()
            removeObsoleteEditorArtifactsAfterMarkedPublication(baseURL: liveURL.deletingLastPathComponent())
            publishImJson(from: datasource, liveURL: liveURL)
        }
    }

    func publishColdSnapshot() throws {
        defer { startFirstStart() }
        guard DatabaseHosting.current.keepsKeyboardCopy else { return }
        try database.withPublication { datasource in
            let liveURL = URL(fileURLWithPath: datasource.dbPath())
            _ = try applyEditorFenceBaselineIfNeeded(liveURL: liveURL)
            try ColdPublisher(liveColdDatabaseURL: liveURL,
                              appGroupBaseURL: liveURL.deletingLastPathComponent()).publish()
            removeObsoleteEditorArtifactsAfterMarkedPublication(baseURL: liveURL.deletingLastPathComponent())
            publishImJson(from: datasource, liveURL: liveURL)
        }
    }

    @discardableResult
    private func applyEditorFenceBaselineIfNeeded(liveURL: URL) throws -> Bool {
        if try Self.protocolMarker(in: liveURL) {
            let queue = try Self.readOnlyQueue(liveURL)
            defer { Self.closeQueue(queue, label: liveURL.path) }
            return try !queue.read(LastPublication.isThere)
        }
        // Only for a database of LIME 6. A damaged snapshot is like none. Otherwise not even a restore could be published.
        let snapshotURL = SyncPaths.oldSnapshot(liveURL.deletingLastPathComponent())
        let hasSnapshot = try Self.isReadable(snapshotURL)

        // After a restore the keyboard takes over everything, so the old snapshot does not matter. An Android
        // backup can also have other columns.
        guard hasSnapshot,
              !(try Self.isRestored(liveURL, since: snapshotURL)) else {
            let connection = try SyncDatabaseConnection(databaseURL: liveURL)
            try connection.write { db in
                try Self.ensureColdIntentTables(in: db)
                try Self.upsertMeta("editor_fence_protocol", value: "1", in: db)
            }
            return true
        }

        let comparisons = try Self.compareEditorTables(liveURL: liveURL, snapshotURL: snapshotURL)
        let needsReplace = comparisons.filter(\.needsReplace)
        let connection = try SyncDatabaseConnection(databaseURL: liveURL)
        try connection.write { db in
            try Self.ensureColdIntentTables(in: db)
            for comparison in comparisons {
                let currentRevision = try Self.revision(for: comparison.table, in: db)
                if currentRevision != comparison.liveRevision,
                   !(try Self.hasFence(table: comparison.table, revision: currentRevision, in: db)) {
                    throw DBServerError.retryableEditorBaseline("revision changed without a fence: \(comparison.table)")
                }
            }
            for comparison in needsReplace {
                let currentRevision = try Self.revision(for: comparison.table, in: db)
                let revision = max(currentRevision, comparison.publishedRevision) + 1
                try Self.upsertMeta("rev:\(comparison.table)", value: String(revision), in: db)
                try db.execute(sql: """
                    INSERT INTO editor_table_fence(tbl, action, revision)
                    VALUES (?, 'replace', ?)
                    ON CONFLICT(tbl) DO UPDATE SET
                        action = excluded.action,
                        revision = excluded.revision
                    """, arguments: [comparison.table, revision])
                try db.execute(sql: "DELETE FROM editor_fence WHERE tbl = ? AND revision <= ?",
                               arguments: [comparison.table, revision])
            }
            try Self.upsertMeta("editor_fence_protocol", value: "1", in: db)
        }
        return true
    }

    private static func isReadable(_ url: URL) throws -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        do {
            let queue = try readOnlyQueue(url)
            defer { closeQueue(queue, label: url.path) }
            _ = try queue.read { db in
                (try revisionMap(in: db), try SyncMetaStore.epochUUID(in: db))
            }
            return true
        } catch let error as DatabaseError where DatabaseFile.isDamage(error) {
            return false
        }
    }

    /// True if the database was restored and the keyboard cannot see it yet.
    private static func isRestored(_ liveURL: URL, since snapshotURL: URL) throws -> Bool {
        func epoch(_ url: URL) throws -> String? {
            let queue = try readOnlyQueue(url)
            defer { closeQueue(queue, label: url.path) }
            return try queue.read(SyncMetaStore.epochUUID)
        }
        guard let live = try epoch(liveURL) else { return false }
        return try live != epoch(snapshotURL)
    }

    private struct EditorBaselineComparison {
        let table: String
        let liveRevision: Int
        let publishedRevision: Int
        let needsReplace: Bool
    }

    private static func compareEditorTables(liveURL: URL,
                                            snapshotURL: URL) throws -> [EditorBaselineComparison] {
        let liveQueue = try readOnlyQueue(liveURL)
        defer { closeQueue(liveQueue, label: liveURL.path) }
        let snapshotExists = FileManager.default.fileExists(atPath: snapshotURL.path)
        let snapshotQueue = snapshotExists ? try readOnlyQueue(snapshotURL) : nil
        defer {
            if let snapshotQueue {
                closeQueue(snapshotQueue, label: snapshotURL.path)
            }
        }

        let liveState = try liveQueue.read { db in
            try BaselineReadState(tables: editorManagedTables(in: db),
                                  revisions: revisionMap(in: db))
        }
        let snapshotState = try snapshotQueue?.read { db in
            try BaselineReadState(tables: editorManagedTables(in: db),
                                  revisions: revisionMap(in: db))
        } ?? BaselineReadState(tables: [], revisions: [:])
        let tables = liveState.tables.union(snapshotState.tables).sorted()
#if DEBUG
        try ColdPublisher.testHook?(.snapshotIsBeingRead)
#endif

        return try tables.map { table in
            let liveRevision = liveState.revisions[table] ?? 0
            let publishedRevision = snapshotState.revisions[table] ?? 0
            let needsReplace: Bool
            if !snapshotState.tables.contains(table), liveRevision == 0,
               try liveQueue.read({ try Bool.fetchOne($0, sql: "SELECT NOT EXISTS(SELECT 1 FROM \(table))") }) == true {
                needsReplace = false // This LIME made the table when it opened the database, and there is nothing to take over.
            } else if !liveState.tables.contains(table) || !snapshotState.tables.contains(table) {
                needsReplace = true
            } else {
                let liveColumns = try liveQueue.read { db in try comparableColumns(table: table, in: db) }
                let snapshotColumns = try snapshotQueue!.read { db in try comparableColumns(table: table, in: db) }
                guard liveColumns == snapshotColumns else {
                    throw DBServerError.retryableEditorBaseline("schema mismatch: \(table)")
                }
                let liveRows = try liveQueue.read { db in try contentMultiset(table: table, columns: liveColumns, in: db) }
                let snapshotRows = try snapshotQueue!.read { db in try contentMultiset(table: table, columns: snapshotColumns, in: db) }
                needsReplace = liveRevision > publishedRevision || liveRows != snapshotRows
            }
            return EditorBaselineComparison(table: table,
                                            liveRevision: liveRevision,
                                            publishedRevision: publishedRevision,
                                            needsReplace: needsReplace)
        }
    }

    private struct BaselineReadState {
        let tables: Set<String>
        let revisions: [String: Int]
    }

    private static func readOnlyQueue(_ url: URL) throws -> DatabaseQueue {
        var config = Configuration()
        config.readonly = true
        config.busyMode = .timeout(5) // The keyboard locks the snapshot while it saves what it took over.
        return try DatabaseQueue(path: url.path, configuration: config)
    }

    private static func closeQueue(_ queue: DatabaseQueue, label: String) {
        do {
            try queue.close()
        } catch {
            NSLog("DBServer close failed for \(label): \(error)")
        }
    }

    private static func editorManagedTables(in db: Database) throws -> Set<String> {
        let names = try String.fetchAll(db, sql: """
            SELECT name FROM sqlite_master
            WHERE type = 'table'
            """)
        var result = Set<String>()
        for table in names where isSafeEditorTableName(table) {
            let columns = Set(try tableColumns(table: table, in: db))
            if table == "related" {
                if columns.contains("pword"), columns.contains("cword") {
                    result.insert(table)
                }
            } else if columns.contains("code"), columns.contains("word") {
                result.insert(table)
            }
        }
        return result
    }

    private static func comparableColumns(table: String, in db: Database) throws -> [String] {
        try tableColumns(table: table, in: db)
            .filter { $0 != "_id" }
            .sorted()
    }

    private static func contentMultiset(table: String,
                                        columns: [String],
                                        in db: Database) throws -> [String] {
        guard !columns.isEmpty else {
            let count = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \(quotedIdentifier(table))") ?? 0
            return ["rows|\(count)"]
        }
        let expressions = columns.map { column -> String in
            let q = quotedIdentifier(column)
            return "CASE WHEN \(q) IS NULL THEN 'NULL' ELSE typeof(\(q)) || ':' || quote(\(q)) END"
        }
        let rowKey = expressions.joined(separator: " || char(31) || ")
        let group = columns.map(quotedIdentifier).joined(separator: ", ")
        return try Row.fetchAll(db, sql: """
            SELECT \(rowKey) AS logical_row, COUNT(*) AS multiplicity
            FROM \(quotedIdentifier(table))
            GROUP BY \(group)
            ORDER BY logical_row, multiplicity
            """).map {
                "\($0["logical_row"] as String? ?? "")|\($0["multiplicity"] as Int? ?? 0)"
            }
    }

    private static func tableColumns(table: String, in db: Database) throws -> [String] {
        try Row.fetchAll(db, sql: "PRAGMA table_info(\(quotedIdentifier(table)))")
            .compactMap { $0["name"] as String? }
    }

    private static func revisionMap(in db: Database) throws -> [String: Int] {
        guard try tableExists("sync_meta", in: db) else { return [:] }
        var result: [String: Int] = [:]
        for row in try Row.fetchAll(db, sql: "SELECT key, value FROM sync_meta WHERE key LIKE 'rev:%'") {
            guard let key = row["key"] as String?,
                  let raw = row["value"] as String?,
                  let revision = Int(raw) else { continue }
            result[String(key.dropFirst(4))] = revision
        }
        return result
    }

    private static func protocolMarker(in url: URL) throws -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        let queue = try readOnlyQueue(url)
        defer { closeQueue(queue, label: url.path) }
        return try queue.read { db in
            guard try tableExists("sync_meta", in: db) else { return false }
            return try String.fetchOne(db,
                                       sql: "SELECT value FROM sync_meta WHERE key = 'editor_fence_protocol'") == "1"
        }
    }

    private static func hasFence(table: String, revision: Int, in db: Database) throws -> Bool {
        if try tableExists("editor_table_fence", in: db),
           try Int.fetchOne(db, sql: """
                SELECT 1 FROM editor_table_fence
                WHERE tbl = ? AND revision = ?
                """, arguments: [table, revision]) != nil {
            return true
        }
        guard try tableExists("editor_fence", in: db) else { return false }
        return try Int.fetchOne(db, sql: """
            SELECT 1 FROM editor_fence
            WHERE tbl = ? AND revision = ?
            LIMIT 1
            """, arguments: [table, revision]) != nil
    }

    private static func revision(for table: String, in db: Database) throws -> Int {
        guard try tableExists("sync_meta", in: db) else { return 0 }
        let raw = try String.fetchOne(db,
                                      sql: "SELECT value FROM sync_meta WHERE key = ?",
                                      arguments: ["rev:\(table)"])
        return raw.flatMap(Int.init) ?? 0
    }

    private static func ensureColdIntentTables(in db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE IF NOT EXISTS sync_meta (
                key TEXT PRIMARY KEY,
                value TEXT
            )
            """)
        try db.execute(sql: """
            CREATE TABLE IF NOT EXISTS editor_fence (
                tbl      TEXT    NOT NULL,
                k1       TEXT    NOT NULL,
                k2       TEXT    NOT NULL,
                action   TEXT    NOT NULL CHECK (action IN ('upsert', 'delete')),
                revision INTEGER NOT NULL,
                PRIMARY KEY (tbl, k1, k2)
            ) WITHOUT ROWID
            """)
        try db.execute(sql: """
            CREATE TABLE IF NOT EXISTS editor_table_fence (
                tbl      TEXT PRIMARY KEY,
                action   TEXT    NOT NULL CHECK (action IN ('clear', 'replace')),
                revision INTEGER NOT NULL
            ) WITHOUT ROWID
            """)
        try db.execute(sql: """
            CREATE TABLE IF NOT EXISTS im_lifecycle_intent (
                tbl               TEXT    NOT NULL,
                revision          INTEGER NOT NULL,
                action            TEXT    NOT NULL CHECK (action IN ('install', 'delete')),
                preserve_learning INTEGER NOT NULL CHECK (preserve_learning IN (0, 1)),
                PRIMARY KEY (tbl, revision)
            ) WITHOUT ROWID
            """)
    }

    private static func tableExists(_ table: String, in db: Database) throws -> Bool {
        try (Int.fetchOne(db,
                          sql: "SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name=?",
                          arguments: [table]) ?? 0) > 0
    }

    private static func upsertMeta(_ key: String, value: String, in db: Database) throws {
        try db.execute(sql: """
            INSERT INTO sync_meta(key, value) VALUES (?, ?)
            ON CONFLICT(key) DO UPDATE SET value = excluded.value
            """, arguments: [key, value])
    }

    private static func quotedIdentifier(_ identifier: String) -> String {
        "\"\(identifier.replacingOccurrences(of: "\"", with: "\"\""))\""
    }

    private static func isSafeEditorTableName(_ table: String) -> Bool {
        guard ![
            "im", "keyboard", "sync_meta", "learn_outbox", "editor_fence",
            "editor_table_fence", "im_lifecycle_intent",
        ].contains(table), !table.hasPrefix("sqlite_") else {
            return false
        }
        return table.range(of: #"^[A-Za-z][A-Za-z0-9_]*$"#,
                           options: .regularExpression) != nil
    }

    private func removeObsoleteEditorArtifactsAfterMarkedPublication(baseURL: URL) {
        for url in [
            baseURL.appendingPathComponent("outbox/editor.refresh.request.json"),
            baseURL.appendingPathComponent("outbox/editor.refresh.receipt.json"),
            baseURL.appendingPathComponent("inbox/lifecycle.json"),
        ] {
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            do {
                try FileManager.default.removeItem(at: url)
            } catch {
                NSLog("DBServer: failed to remove obsolete editor artifact %@: %@",
                      url.path, error.localizedDescription)
            }
        }
    }

    /// §1.5: (re)publish cold's `im` table as `im.json` (rows + grouped configs) by atomic
    /// rename, so the keyboard reads it FA-off without opening cold. Runs after every app-side
    /// cold publish. Reads via the concrete cold `datasource`, NOT `imConfigSource`.
    func publishImJson() {
        try? database.withPublication { publishImJson(from: $0, liveURL: URL(fileURLWithPath: $0.dbPath())) }
    }

    private func publishImJson(from datasource: LimeDB, liveURL: URL) {
        guard DatabaseHosting.current.keepsKeyboardCopy else { return }
        let gen = (try? SyncMetaStore(databaseURL: liveURL).generation()) ?? 0
        ImJsonPublisher.publish(from: datasource, generation: gen,
                                to: SyncPaths.imJSON(liveURL.deletingLastPathComponent()))
    }

    /// §1.5: an `im`-metadata edit (rename / enable-disable / layout) changes no table
    /// content, so it bumps only `generation` (a bare `publish()`) — NOT a per-table `rev` —
    /// and republishes `im.json`. The keyboard's next `scanAndApply` sees the moved generation,
    /// returns true, and the runtime rebuild re-reads the fresh `im.json`. Replaces the removed
    /// `im` inbox writes and the wholesale hot mirror.
    // ponytail: publish per edit; debounce to screen-exit if VACUUM churn bites
    private func mutateAndPublishColdMetadata(_ mutation: (LimeDB) -> Void) {
        try? database.withPublication { datasource in
            mutation(datasource)
            guard DatabaseHosting.current.keepsKeyboardCopy else { return }
            let liveURL = URL(fileURLWithPath: datasource.dbPath())
            defer { publishImJson(from: datasource, liveURL: liveURL) }
            try ColdPublisher(liveColdDatabaseURL: liveURL,
                              appGroupBaseURL: liveURL.deletingLastPathComponent()).publish()
        }
    }

    /// Puts the app's list of input methods into a backup from the keyboard, whose own list is old.
    func copyImList(intoBackup backupURL: URL) throws {
        try database.withLiveAccess { try copyImList(from: URL(fileURLWithPath: $0.dbPath()), to: backupURL) }
    }

    private func copyImList(from liveURL: URL, to backupURL: URL) throws {
        let app = try SyncDatabaseConnection(databaseURL: liveURL)
        let backup = try SyncDatabaseConnection(databaseURL: backupURL)
        try app.read { appDB in
            try backup.write { db in
                let known = Set(try Self.tableColumns(table: "im", in: db))
                let columns = try Self.tableColumns(table: "im", in: appDB)
                    .filter { $0 != "_id" && known.contains($0) }
                    .map(Self.quotedIdentifier)
                guard !columns.isEmpty else { throw DBServerError.archiveCreationFailed }
                let list = columns.joined(separator: ", ")
                // The row of the emoji belongs to the emoji in the backup.
                try db.execute(sql: "DELETE FROM im WHERE code IS NOT 'emoji'")
                let insert = try db.makeStatement(sql: """
                    INSERT INTO im (\(list)) VALUES (\(columns.map { _ in "?" }.joined(separator: ", ")))
                    """)
                // The values stay as they are: `disable` can be a number or a text.
                let rows = try Row.fetchCursor(appDB, sql: "SELECT \(list) FROM im WHERE code IS NOT 'emoji' ORDER BY _id")
                while let row = try rows.next() {
                    try insert.execute(arguments: StatementArguments(row.databaseValues))
                }
            }
        }
        try app.close()
        try backup.close()
        try DatabaseFile.foldIntoOneFile(backupURL)
    }

    func liveDatabaseURL() -> URL {
        if let path = datasource?.dbPath(), !path.isEmpty {
            return URL(fileURLWithPath: path)
        }
        return dataDirURL.appendingPathComponent(Self.databaseName)
    }

    // MARK: - 1. isDatabaseOnHold
    func isDatabaseOnHold() -> Bool {
        return datasource?.isDatabaseOnHold() ?? false
    }

    // MARK: - 2. importTxtTable
    /// Imports a text mapping file (.lime / .cin / delimited) into the specified table.
    /// - Parameters:
    ///   - sourcefile: URL of the text file to import.
    ///   - tablename: Target table name.
    ///   - progress: Optional closure receiving (statusMessage, percentDone).
    func importTxtTable(sourcefile: URL?, tablename: String, progress: ((_ message: String, _ percent: Int) -> Void)? = nil) {
        guard let sourcefile = sourcefile else {
            print("[DBServer] importTxtTable: sourcefile is nil")
            return
        }
        guard FileManager.default.fileExists(atPath: sourcefile.path) else {
            print("[DBServer] importTxtTable: file does not exist at \(sourcefile.path)")
            return
        }
        guard let ds = datasource else {
            print("[DBServer] importTxtTable: datasource is nil")
            return
        }

        ds.setFinish(false)
        ds.setFilename(sourcefile)
        ds.importTxtFileAsync(at: sourcefile.path, tableName: tablename, progress: progress.map { cb in
            { count in cb("Imported \(count) records", 0) }
        }, completion: { [weak ds] _ in
            ds?.resetCache()
        })
    }

    // MARK: - 3 & 4. exportTxtTable
    @discardableResult
    func exportTxtTable(table: String, targetFile: URL, imConfigList: [LimeImConfigRow]?, progress: ((_ message: String, _ percent: Int) -> Void)? = nil) -> Bool {
        guard let ds = datasource else {
            print("[DBServer] exportTxtTable: datasource is nil")
            return false
        }
        // A file without words would look like a good one.
        return ds.tableHasData(table) && ds.exportTxtTable(table, targetFile: targetFile, imConfig: imConfigList)
    }

    @discardableResult
    func exportTxtTable(table: String, targetFile: URL, imConfigList: [LimeImConfigRow]?) -> Bool {
        return exportTxtTable(table: table, targetFile: targetFile, imConfigList: imConfigList, progress: nil)
    }

    // MARK: - 5. importDbRelated
    /// Imports related words from a database or from a ZIP with exactly one database. See
    /// `LimeDB.importDbRelated`. The app also hands them to the keyboard.
    func importDbRelated(sourcedb: URL) throws {
        guard let ds = datasource else { throw DBServerError.datasourceUnavailable }
        guard FileManager.default.fileExists(atPath: sourcedb.path) else {
            throw DBServerError.fileNotFound(sourcedb.path)
        }
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("limehd_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        var databaseURL = tempDir.appendingPathComponent("related.db")
        let handle = try FileHandle(forReadingFrom: sourcedb)
        let isZip = try handle.read(upToCount: 4)?.starts(with: [0x50, 0x4B]) == true
        try handle.close()
        if isZip {
            let files = try unzipReturningFiles(source: sourcedb, targetDir: tempDir)
            guard files.count == 1 else { throw DBServerError.invalidRelatedFile }
            databaseURL = files[0]
        } else {
            try FileManager.default.copyItem(at: sourcedb, to: databaseURL)
        }
        try ds.importDbRelated(databaseURL)
        if !database.tracksHotLearning { try publishPendingEditorChanges() }
    }

    // MARK: - 6. importZippedDbRelated
    func importZippedDbRelated(compressedSourceDB: URL) throws {
        try importDbRelated(sourcedb: compressedSourceDB)
    }

    // MARK: - 7. importDb
    /// Imports a database file into the specified IM table.
    /// Matches Java `DBServer.importDb(File, String)` which calls
    /// `datasource.importDb(file, tables, overwriteRelated=false, overwriteExisting=true)`.
    /// Note the LimeDB.swift signature uses `(overwriteExisting, includeRelated)`.
    func importDb(sourceDbFile: URL, tableName: String) {
        guard let ds = datasource else { return }
        ds.importDb(sourceFile: sourceDbFile, tableNames: [tableName],
                    overwriteExisting: true, includeRelated: false)
    }

    // MARK: - 8. importZippedDb
    func importZippedDb(sourceDbFile: URL, tableName: String) {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("limehd_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        do {
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            let unzippedURLs = try unzipReturningFiles(source: sourceDbFile, targetDir: tempDir)
            guard unzippedURLs.count == 1 else {
                print("[DBServer] importZippedDb: expected 1 file in zip, found \(unzippedURLs.count)")
                return
            }
            guard let ds = datasource else { return }
            ds.importDb(sourceFile: unzippedURLs[0], tableNames: [tableName],
                        overwriteExisting: true, includeRelated: false)
            ds.resetCache()
        } catch {
            print("[DBServer] importZippedDb: error — \(error)")
        }
    }

    // MARK: - 9. backupDatabase
    /// Backs up the database + shared preferences to the specified file URL.
    /// - Parameter uri: Destination file URL. For document-picker URLs the caller should
    ///   have already started the security-scoped resource; we also start it defensively.
    func backupDatabase(uri: URL, progress: Progress? = nil) throws {
        guard let ds = datasource else {
            throw DBServerError.datasourceUnavailable
        }
        // Capture the live DB path so the post-backup reopen targets the exact
        // file the datasource was using (matches injected test DBs as well as
        // the production App Group path).
        let livePath = ds.dbPath()

        // Start security-scoped access on the destination URL for document-picker sources.
        let startedScopedAccess = uri.startAccessingSecurityScopedResource()
        defer { if startedScopedAccess { uri.stopAccessingSecurityScopedResource() } }

        let dataDir = dataDirURL
        let fileSharedPrefsBackup = dataDir.appendingPathComponent(DBServer.sharedPrefsBackupName)
        let filePreferenceManifest = dataDir.appendingPathComponent(DBServer.preferenceManifestPath)
        // Remove existing shared prefs backup
        try? FileManager.default.removeItem(at: fileSharedPrefsBackup)
        backupDefaultSharedPreference(file: fileSharedPrefsBackup)
        try? FileManager.default.removeItem(at: filePreferenceManifest)
        backupPreferenceCompatibilityManifest(file: filePreferenceManifest)

        // Hold DB and close before zipping
        ds.holdDBConnection()
        closeDatabase()

        // Use a unique temp file to avoid TOCTOU / concurrent-invocation races.
        let tempZip = FileManager.default.temporaryDirectory
            .appendingPathComponent("lime_backup_\(UUID().uuidString).zip")
        try? FileManager.default.removeItem(at: tempZip)

        defer {
            // closeDatabase() above called dbQueue.close(), permanently shutting
            // GRDB's queue down. LimeDB.openDBConnection() is a no-op stub on iOS,
            // so without rebuilding the datasource here every later write hits
            // "SQLite error 21 - out of memory" (SQLITE_MISUSE on a closed handle):
            // IM list reads return empty and reinstall fails until the app is
            // relaunched. Mirror restoreDatabase()'s rebuild pattern.
            datasource = nil
            datasource = try? database.makeLimeDB(path: livePath)
            datasource?.unHoldDBConnection()
            try? FileManager.default.removeItem(at: fileSharedPrefsBackup)
            try? FileManager.default.removeItem(at: filePreferenceManifest)
            try? FileManager.default.removeItem(at: tempZip)
        }

        do {
            let live = URL(fileURLWithPath: livePath)
            let dbURL = try DatabaseHosting.current.backupSource(of: live)
            defer { if dbURL != live { try? FileManager.default.removeItem(at: dbURL.deletingLastPathComponent()) } }
            let journalURL = dbURL.deletingLastPathComponent()
                .appendingPathComponent(DBServer.databaseJournal)

            // Build file list
            var filesToZip: [(URL, String)] = []
            if FileManager.default.fileExists(atPath: dbURL.path) {
                filesToZip.append((dbURL, DBServer.databaseName))
            }
            if FileManager.default.fileExists(atPath: journalURL.path) {
                filesToZip.append((journalURL, DBServer.databaseJournal))
            }
            if FileManager.default.fileExists(atPath: fileSharedPrefsBackup.path) {
                filesToZip.append((fileSharedPrefsBackup, DBServer.sharedPrefsBackupName))
            }
            if FileManager.default.fileExists(atPath: filePreferenceManifest.path) {
                filesToZip.append((filePreferenceManifest, DBServer.preferenceManifestPath))
            }
            guard filesToZip.contains(where: { $0.1 == DBServer.databaseName }) else {
                throw DBServerError.fileNotFound(DBServer.databaseName)
            }

            // Create zip archive
            let archive = try Archive(url: tempZip, accessMode: .create)
            if let progress = progress {
                progress.totalUnitCount = filesToZip.reduce(Int64(0)) { $0 + archive.totalUnitCountForAddingItem(at: $1.0) }
            }
            for (fileURL, entryName) in filesToZip {
                if let progress = progress {
                    // makeProgressForAddingItem is internal in ZIPFoundation, so build
                    // the child Progress ourselves from the public byte-count helper.
                    let entryUnits = archive.totalUnitCountForAddingItem(at: fileURL)
                    let entryProgress = Progress(totalUnitCount: entryUnits)
                    progress.addChild(entryProgress, withPendingUnitCount: entryUnits)
                    try archive.addEntry(with: entryName, fileURL: fileURL, progress: entryProgress)
                } else {
                    try archive.addEntry(with: entryName, fileURL: fileURL)
                }
            }
            guard DBServer.fileSizeBytes(at: tempZip) > 0 else {
                throw DBServerError.archiveCreationFailed
            }

            // Mark the temp zip with complete file protection (contains user dictionary data).
            try? FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.complete], ofItemAtPath: tempZip.path)

            // Copy temp zip to destination URI, removing any existing file first
            // (copyItem throws on collision — that would silently drop the backup).
            try? FileManager.default.removeItem(at: uri)
            try FileManager.default.copyItem(at: tempZip, to: uri)
            guard FileManager.default.fileExists(atPath: uri.path),
                  DBServer.fileSizeBytes(at: uri) > 0 else {
                throw DBServerError.archiveCreationFailed
            }
            // Apply protection on the destination too.
            try? FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.complete], ofItemAtPath: uri.path)
        } catch {
            print("[DBServer] backupDatabase: error — \(error)")
            throw error
        }
    }

    // MARK: - 10. restoreDatabase (URL)
    func restoreDatabase(uri: URL) throws {
        // Start security-scoped access for document-picker URLs.
        let startedScopedAccess = uri.startAccessingSecurityScopedResource()
        defer { if startedScopedAccess { uri.stopAccessingSecurityScopedResource() } }

        let tempZip = FileManager.default.temporaryDirectory
            .appendingPathComponent(DBServer.databaseBackupName + "_restore_\(UUID().uuidString).zip")
        defer { try? FileManager.default.removeItem(at: tempZip) }

        // Use NSFileCoordinator so File Provider extensions (Google Drive, Dropbox, etc.)
        // download the file content before we copy it. Without this, copyItem silently
        // fails for cloud-backed files that are not yet local.
        var coordinatorError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: uri, options: .withoutChanges, error: &coordinatorError) { coordinatedURL in
            do {
                try FileManager.default.copyItem(at: coordinatedURL, to: tempZip)
            } catch {
                copyError = error
            }
        }
        if let err = coordinatorError ?? copyError {
            print("[DBServer] restoreDatabase(url): error copying file — \(err)")
            throw err
        }
        try validateRestoreFile(at: tempZip.path)
        try restoreDatabase(srcFilePath: tempZip.path)
    }

    // MARK: - 11. restoreDatabase (path)
    func restoreDatabase(srcFilePath: String?) throws {
        guard let srcFilePath = srcFilePath, !srcFilePath.isEmpty else {
            print("[DBServer] restoreDatabase: srcFilePath is nil or empty")
            throw DBServerError.invalidRestoreSource("備份檔路徑是空的")
        }
        try validateRestoreFile(at: srcFilePath)
        let dataDir = dataDirURL
        let sharedPrefBackup = dataDir.appendingPathComponent(DBServer.sharedPrefsBackupName)
        let preferenceManifest = dataDir.appendingPathComponent(DBServer.preferenceManifestPath)
        // Everything that can fail happens with a copy beside the live database.
        let tempDBPath = dataDir.appendingPathComponent(DBServer.databaseName + ".restore_tmp")

        func removeTemporaryFiles() {
            DatabaseFile.discard(tempDBPath)
            try? FileManager.default.removeItem(at: preferenceManifest)
            try? FileManager.default.removeItem(at: sharedPrefBackup)
        }
        removeTemporaryFiles()
        defer { removeTemporaryFiles() }

        do {
            let archive: Archive
            do {
                archive = try Archive(url: URL(fileURLWithPath: srcFilePath), accessMode: .read)
            } catch {
                print("[DBServer] restoreDatabase: cannot open archive at \(srcFilePath): \(error)")
                throw DBServerError.invalidRestoreArchive(srcFilePath)
            }
            // The database is "lime.db" on iOS and "databases/lime.db" on Android. If the user packed the backup again,
            // the folder of the backup comes first.
            let files = archive.filter { $0.type == .file }.map { (name: DBServer.backupEntryName($0.path), entry: $0) }
            let databases = files.filter { ($0.name as NSString).lastPathComponent == DBServer.databaseName }
            guard databases.count < 2 else { throw DBServerError.severalDatabasesInRestoreArchive }
            guard let backup = databases.first else {
                print("[DBServer] restoreDatabase: lime.db not found in archive")
                throw DBServerError.missingDatabaseInRestoreArchive
            }
            try archive.extractChecked(backup.entry, to: tempDBPath)
            try? FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.complete], ofItemAtPath: tempDBPath.path)
            // SQLite finds the journal of an old backup only under this name.
            if let journal = files.first(where: { $0.name == backup.name + "-journal" }) {
                try archive.extractChecked(journal.entry, to: URL(fileURLWithPath: tempDBPath.path + "-journal"))
            }
            if let manifest = files.first(where: { ("/" + $0.name).hasSuffix("/" + DBServer.preferenceManifestPath) }) {
                try? FileManager.default.createDirectory(
                    at: preferenceManifest.deletingLastPathComponent(), withIntermediateDirectories: true)
                try archive.extractChecked(manifest.entry, to: preferenceManifest)
            }
            if let settings = files.first(where: { ($0.name as NSString).lastPathComponent == DBServer.sharedPrefsBackupName }) {
                try archive.extractChecked(settings.entry, to: sharedPrefBackup)
            }
            try validateRestoreFile(at: tempDBPath.path)
            try DatabaseFile.checkBackup(tempDBPath)
#if os(iOS)
            try installWithSafetyCopy(tempDBPath)
#else
            try installRestoredDatabase(tempDBPath)
#endif
        } catch {
            print("[DBServer] restoreDatabase: the old database stays — \(error)")
            throw error
        }

        if !restorePreferenceCompatibilityManifest(file: preferenceManifest),
           FileManager.default.fileExists(atPath: sharedPrefBackup.path) {
            restoreDefaultSharedPreference(file: sharedPrefBackup)
        }
        if let data = try? Data(contentsOf: preferenceManifest), PreferenceBackupAdapter.isFromIphone(data) {
            do {
                try datasource?.fitRestoredPhoneticLayout(to: preferences.phoneticKeyboardType)
            } catch {
                print("[DBServer] restoreDatabase: the layout of 注音 stays — \(error)")
            }
        }
        markDatabaseReplaced()
    }

    /// The archive of a backup, before anything is taken out of it: it is a ZIP file, not too large, and each name stays
    /// in its folder.
    static func checkRestoreArchive(_ url: URL) throws {
        let handle = try? FileHandle(forReadingFrom: url)
        defer { try? handle?.close() }
        guard (try? handle?.read(upToCount: 4))?.starts(with: [0x50, 0x4B]) == true,
              let archive = try? Archive(url: url, accessMode: .read) else {
            throw DBServerError.invalidRestoreArchive(url.path)
        }
        var totalBytes: UInt64 = 0
        var count = 0
        for entry in archive where entry.type != .directory {
            count += 1
            if count > 10_000 { throw DBServerError.zipBombDetected }
            totalBytes = totalBytes &+ UInt64(entry.uncompressedSize)
            if totalBytes > 500 * 1024 * 1024 { throw DBServerError.zipBombDetected }
            if entry.compressedSize > 0 {
                let ratio = Double(entry.uncompressedSize) / Double(entry.compressedSize)
                if ratio > 100 { throw DBServerError.zipBombDetected }
            }
            let name = DBServer.backupEntryName(entry.path)
            let components = name.split(separator: "/", omittingEmptySubsequences: true)
            if name.isEmpty || name.hasPrefix("/") || components.contains(where: { $0 == ".." }) {
                throw DBServerError.unsafeZipEntry(entry.path)
            }
        }
    }

    /// LIME for Android wrote "/databases/lime.db" from 2015 to 2025. Some Windows programs write a backslash for "/".
    static func backupEntryName(_ path: String) -> String {
        let name = path.replacingOccurrences(of: "\\", with: "/")
        return name.hasPrefix("/") ? String(name.dropFirst()) : name
    }

#if os(iOS)
    // MARK: - Safety copy

    /// `installRestoredDatabase` after a safety copy of the present data. Without the copy, nothing changes.
    private func installWithSafetyCopy(_ newFile: URL) throws {
        try database.alone {
            let copy = try makeSafetyCopy()
            let live = dataDirURL.appendingPathComponent(Self.databaseName)
            do {
                try installRestoredDatabase(newFile)
            } catch {
                // The old data is still there, so its new copy must not push out an older one. If lime.db cannot be
                // used now, the copy can be the only good one.
                if let copy, datasource != nil, (try? DatabaseFile.isDamaged(live)) == false {
                    try? FileManager.default.removeItem(at: copy)
                }
                throw error
            }
            SafetyBackup.trim(of: live)
        }
    }

    /// A backup package of lime-core with the settings. Nil: LIME keeps the database closed and asks for a backup, so
    /// there are no data of LIME to copy.
    private func makeSafetyCopy() throws -> URL? {
        guard let datasource else {
            if case DBServerError.repairNeedsBackup = database.unavailableError { return nil }
            throw DBServerError.noSafetyCopy(database.unavailableError.localizedDescription)
        }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("limehd_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let settings = folder.appendingPathComponent("lime_prefs.json")
            let defaults = UserDefaults(suiteName: DBServer.appGroupID) ?? UserDefaults.standard
            try writeProtected(try DatabaseHosting.current.preferenceManifest(from: defaults), to: settings)
            let live = URL(fileURLWithPath: datasource.dbPath())
            let copy = try SafetyBackup.next(of: live)
            do {
                try LimeCore.writePackage(database: live, settings: settings, output: copy).orThrow()
            } catch {
                try? FileManager.default.removeItem(at: copy)
                throw error
            }
            return copy
        } catch let failure as LimeCore.Failure {
            throw DBServerError.noSafetyCopy("錯誤代碼 \(failure.result.code)")
        } catch {
            throw DBServerError.noSafetyCopy(DBServerError.forUser(error).localizedDescription)
        }
    }

    /// After a damaged lime.db, the keyboard takes over the data that is there now, as after a restore.
    private func publishRecoveredDatabase() {
        let marker = DatabaseFile.unpublishedRecovery(dataDirURL)
        guard FileManager.default.fileExists(atPath: marker.path) else { return }
        do {
            try publishColdSnapshot()
            markDatabaseReplaced()
            try FileManager.default.removeItem(at: marker)
        } catch {
            print("[DBServer] the recovered database is not published yet: \(error)")
        }
    }
#endif

    /// Brings a checked database to the present version and puts it in the place of the live one.
    /// Not private, for the tests.
    func installRestoredDatabase(_ newFile: URL) throws {
        try database.alone { try replaceDatabase(withRestored: newFile) }
    }

    private func replaceDatabase(withRestored newFile: URL) throws {
        // If the file is gone, SQLite makes a new and empty one under its name. That must never be restored.
        let number = try? DatabaseFile.fileNumber(newFile.path)
        guard let number else { throw DBServerError.fileNotFound(newFile.lastPathComponent) }
        do {
            try database.makeLimeDB(path: newFile.path).closeForReplacement()
            // It tells the keyboard to take over the whole database. It goes in place together with the data,
            // so that LIME publishes the data later, also if it is stopped now.
            _ = try SyncMetaStore(databaseURL: newFile).replaceEpochUUID()
        } catch let error as DatabaseError {
            throw DatabaseFile.backupError(error)
        }
        guard try DatabaseFile.fileNumber(newFile.path) == number else {
            throw DBServerError.fileNotFound(newFile.lastPathComponent)
        }
        let base = dataDirURL
        _ = datasource // Opening can need the same lock.
        // The keyboard may be writing learned words into this database.
        let lock = try KeyboardFlushLock.shared(baseURL: base)
        guard try lock.lock(timeout: 5) else { throw DBServerError.databaseBusy }
        defer { try? lock.unlock() }

        try replaceLiveDatabase(base.appendingPathComponent(DBServer.databaseName), with: newFile, isOtherData: true)
        // It speaks of the data before this restore.
        clearForeignRestoreNotice()
        guard let datasource else { throw DBServerError.datasourceUnavailable }
        datasource.checkAndUpdateRelatedTable()
        datasource.createMissingCodeIndexes()
    }

    // MARK: - After LIME 6.1.38 restored the database of another app

    /// Why there is no database, or nil if it is open or can be opened now.
    func openProblem() -> String? {
        datasource == nil ? database.unavailableError.localizedDescription : nil
    }

    /// The message that LIME put its old data back, until the user has seen it.
    func foreignRestoreNotice() -> String? {
#if os(iOS)
        if datasource != nil, !database.tracksHotLearning {
            publishRecoveredDatabase()
            if let text = try? String(contentsOf: DatabaseFile.recoveryNotice(dataDirURL), encoding: .utf8) { return text }
        }
#endif
        guard datasource != nil,
              FileManager.default.fileExists(atPath: DatabaseFile.foreignRestoreNotice(dataDirURL).path) else { return nil }
        return "先前還原的檔案不是萊姆的備份，萊姆已恢復還原前的資料。之後安裝的輸入法和新增的詞請重新加入。"
    }

    func clearForeignRestoreNotice() {
        try? FileManager.default.removeItem(at: DatabaseFile.foreignRestoreNotice(dataDirURL))
        try? FileManager.default.removeItem(at: DatabaseFile.recoveryNotice(dataDirURL))
    }

    private func validateRestoreFile(at path: String) throws {
        guard FileManager.default.fileExists(atPath: path) else {
            print("[DBServer] restoreDatabase: file not found at \(path)")
            throw DBServerError.fileNotFound(path)
        }
        let size = ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.uint64Value ?? 0
        guard size > 0 else {
            print("[DBServer] restoreDatabase: file is empty at \(path)")
            throw DBServerError.emptyRestoreFile(path)
        }
    }

    // MARK: - 12. backupDefaultSharedPreference
    /// Serialises the restore-allowed subset of UserDefaults to a plist file.
    /// Only keys in `restoreAllowedKeys` are persisted so an attacker-crafted
    /// backup cannot smuggle arbitrary preferences back in on restore.
    func backupDefaultSharedPreference(file: URL) {
        try? FileManager.default.removeItem(at: file)

        let defaults = UserDefaults(suiteName: DBServer.appGroupID) ?? UserDefaults.standard
        let full = defaults.dictionaryRepresentation()
        var filtered: [String: Any] = [:]
        for (key, value) in full where DBServer.restoreAllowedKeys.contains(key) {
            filtered[key] = value
        }

        do {
            let data = try PropertyListSerialization.data(fromPropertyList: filtered,
                                                          format: .binary, options: 0)
            try writeProtected(data, to: file)
        } catch {
            print("[DBServer] backupDefaultSharedPreference: error — \(error)")
        }
    }

    func backupPreferenceCompatibilityManifest(file: URL) {
        let defaults = UserDefaults(suiteName: DBServer.appGroupID) ?? UserDefaults.standard
        do {
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            let data = try DatabaseHosting.current.preferenceManifest(from: defaults)
            try writeProtected(data, to: file)
        } catch {
            print("[DBServer] backupPreferenceCompatibilityManifest: error — \(error)")
        }
    }

    /// A process has no suite of its own name, as the input method of the Mac: its standard preferences then.
    func markDatabaseReplaced(suite: String? = nil) {
        let defaults = UserDefaults(suiteName: suite ?? DBServer.appGroupID) ?? UserDefaults.standard
        defaults.set(defaults.integer(forKey: DBServer.databaseGenerationKey) + 1,
                     forKey: DBServer.databaseGenerationKey)
        defaults.synchronize()
    }

    @discardableResult
    func restorePreferenceCompatibilityManifest(file: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: file.path) else { return false }
        let defaults = UserDefaults(suiteName: DBServer.appGroupID) ?? UserDefaults.standard
        do {
            let data = try Data(contentsOf: file)
            return try DatabaseHosting.current.restorePreferenceManifest(data, into: defaults)
        } catch {
            print("[DBServer] restorePreferenceCompatibilityManifest: error — \(error)")
            return false
        }
    }

    // MARK: - 13. restoreDefaultSharedPreference
    /// Reads a plist file back into UserDefaults, applying an allowlist + size cap.
    func restoreDefaultSharedPreference(file: URL) {
        guard FileManager.default.fileExists(atPath: file.path) else {
            print("[DBServer] restoreDefaultSharedPreference: file not found")
            return
        }
        // Cap file size to defeat DoS via absurdly large plists.
        let attrs = try? FileManager.default.attributesOfItem(atPath: file.path)
        if let size = (attrs?[.size] as? NSNumber)?.intValue, size > DBServer.maxPlistBytes {
            print("[DBServer] restoreDefaultSharedPreference: plist exceeds size cap (\(size) bytes)")
            return
        }
        do {
            let data = try Data(contentsOf: file)
            guard data.count <= DBServer.maxPlistBytes else {
                print("[DBServer] restoreDefaultSharedPreference: in-memory size exceeds cap")
                return
            }
            guard let dict = try PropertyListSerialization.propertyList(
                    from: data, format: nil) as? [String: Any] else {
                print("[DBServer] restoreDefaultSharedPreference: invalid plist format")
                return
            }
            let defaults = UserDefaults(suiteName: DBServer.appGroupID) ?? UserDefaults.standard
            // Apply only keys on the allowlist; drop everything else silently.
            for (key, value) in dict where DBServer.restoreAllowedKeys.contains(key) {
                defaults.set(value, forKey: key)
            }
            defaults.synchronize()
        } catch {
            print("[DBServer] restoreDefaultSharedPreference: error — \(error)")
        }
    }

    // MARK: - 14. unzip
    /// Java-compat wrapper that writes every archive entry to the single `targetFile`
    /// path under `targetFolder` (last entry wins — mirrors the Java version).
    /// The zip-bomb cap still applies to the archive as a whole.
    func unzip(source: URL, targetFolder: String, targetFile: String, removeOriginal: Bool) {
        guard FileManager.default.fileExists(atPath: source.path) else {
            print("[DBServer] unzip: source file does not exist at \(source.path)")
            return
        }
        let targetFolderURL = URL(fileURLWithPath: targetFolder)
        // Validate that `targetFile` itself is a safe filename (no traversal).
        guard let outputURL = safeDestination(forEntryPath: targetFile, in: targetFolderURL) else {
            print("[DBServer] unzip: unsafe targetFile path rejected: \(targetFile)")
            return
        }

        do {
            try FileManager.default.createDirectory(at: targetFolderURL, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: outputURL)

            let archive = try Archive(url: source, accessMode: .read)
            // Enforce zip-bomb caps on the archive before extracting.
            _ = try validatedEntries(of: archive, targetDir: targetFolderURL)

            var extracted = false
            for entry in archive {
                try archive.extractChecked(entry, to: outputURL)
                extracted = true
            }
            if !extracted {
                print("[DBServer] unzip: no entries found in archive")
            } else {
                try? FileManager.default.setAttributes(
                    [.protectionKey: FileProtectionType.complete], ofItemAtPath: outputURL.path)
            }
            if removeOriginal {
                try? FileManager.default.removeItem(at: source)
            }
        } catch {
            print("[DBServer] unzip: error — \(error)")
        }
    }

    // MARK: - 15. zip
    func zip(source: URL, targetFolder: String, targetFile: String) {
        guard FileManager.default.fileExists(atPath: source.path),
              !source.hasDirectoryPath else {
            print("[DBServer] zip: source file does not exist or is a directory: \(source.path)")
            return
        }
        let targetFolderURL = URL(fileURLWithPath: targetFolder)
        let outputURL = targetFolderURL.appendingPathComponent(targetFile)

        do {
            try FileManager.default.createDirectory(at: targetFolderURL, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: outputURL)

            let archive = try Archive(url: outputURL, accessMode: .create)
            // Use only the file name as the entry name (mirrors Java's ZipEntry(sourceFile.getName()))
            try archive.addEntry(with: source.lastPathComponent, fileURL: source)
        } catch {
            print("[DBServer] zip: error — \(error)")
        }
    }

    /// Returns the URL of a bundled blank template file, searching the main bundle
    /// first then the keyboard extension bundle. Returns nil if not bundled.
    /// Android ships these as `R.raw.blank` / `R.raw.blankrelated`; on iOS they
    /// need to be added as resources to the app target.
    private func bundledBlankTemplateURL(named name: String) -> URL? {
        if let url = Bundle.main.url(forResource: name, withExtension: "db") {
            return url
        }
        // Fall back to the keyboard extension's own bundle if we're running inside it.
        for bundle in Bundle.allBundles {
            if let url = bundle.url(forResource: name, withExtension: "db") {
                return url
            }
        }
        return nil
    }

    private func rawTableHasData(databaseURL: URL, tableName: String) throws -> Bool {
        let queue = try DatabaseQueue(path: databaseURL.path)
        defer { try? queue.close() }
        return try queue.read { db in
            let exists = try Int.fetchOne(db,
                sql: "SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name=?",
                arguments: [tableName]) ?? 0
            guard exists > 0 else { return false }
            return try (Int.fetchOne(db,
                sql: "SELECT EXISTS(SELECT 1 FROM \(tableName) LIMIT 1)") ?? 0) > 0
        }
    }

    // MARK: - 16. exportZippedDb
    /// Exports a single IM table to a zipped .db file.
    /// Uses bundled `blank.db` when available, otherwise creates a temporary blank schema.
    @discardableResult
    func exportZippedDb(tableName: String?, targetDbFile: URL?, progressCallback: (() -> Void)? = nil) -> URL? {
        guard let tableName = tableName, let targetDbFile = targetDbFile else {
            print("[DBServer] exportZippedDb: invalid parameters")
            return nil
        }
        guard let ds = datasource else {
            print("[DBServer] exportZippedDb: datasource is nil")
            return nil
        }
        guard ds.isValidTableName(tableName), ds.tableHasData(tableName) else {
            print("[DBServer] exportZippedDb: table is invalid or empty: \(tableName)")
            return nil
        }
        progressCallback?()
        return exportZipped(tableName, template: "blank", to: targetDbFile) {
            ds.prepareBackup(targetFile: $0, tableNames: [tableName], includeRelated: false)
        }
    }

    // MARK: - 17. exportZippedDbRelated
    /// Exports the related-phrase table to a zipped .db file.
    /// Uses bundled `blankrelated.db` when available, otherwise creates a temporary blank schema.
    @discardableResult
    func exportZippedDbRelated(targetFile: URL?, progressCallback: (() -> Void)? = nil) -> URL? {
        guard let targetFile = targetFile else {
            print("[DBServer] exportZippedDbRelated: invalid parameters")
            return nil
        }
        guard let ds = datasource else {
            print("[DBServer] exportZippedDbRelated: datasource is nil")
            return nil
        }
        progressCallback?()
        return exportZipped(DBServer.dbTableRelated, template: "blankrelated", to: targetFile) {
            ds.prepareBackup(targetFile: $0, tableNames: [], includeRelated: true)
        }
    }

    /// Returns nil if the export is not complete or has no rows. Then no file stays.
    private func exportZipped(_ table: String, template: String, to target: URL, _ copyRows: (URL) -> Bool) -> URL? {
        let files = FileManager.default
        let dbFile = files.temporaryDirectory.appendingPathComponent(table + DBServer.databaseExt)
        try? files.removeItem(at: dbFile)
        try? files.removeItem(at: target)
        defer { try? files.removeItem(at: dbFile) }
        do {
            if let blank = bundledBlankTemplateURL(named: template) {
                try files.copyItem(at: blank, to: dbFile)
            }
            let name = table == DBServer.dbTableRelated ? table : "custom"
            guard copyRows(dbFile), try rawTableHasData(databaseURL: dbFile, tableName: name) else {
                throw DBServerError.archiveCreationFailed
            }
            let archive = try Archive(url: target, accessMode: .create)
            try archive.addEntry(with: dbFile.lastPathComponent, fileURL: dbFile)
            try? files.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: target.path)
            return target
        } catch {
            NSLog("[DBServer] the export of \(table) failed: \(error)")
            try? files.removeItem(at: target)
            return nil
        }
    }

    // MARK: - Private zip helpers

    /// Validates a zip entry path is safe to extract under `baseDir`.
    /// Rejects absolute paths, paths containing `..`, and any path whose resolved
    /// destination would escape the base directory (zip-slip defence, CWE-22).
    private func safeDestination(forEntryPath entryPath: String, in baseDir: URL) -> URL? {
        // Reject empty, absolute, or traversal paths up front.
        if entryPath.isEmpty || entryPath.hasPrefix("/") { return nil }
        let components = entryPath.split(separator: "/", omittingEmptySubsequences: true)
        if components.contains("..") { return nil }
        let candidate = baseDir.appendingPathComponent(entryPath).standardizedFileURL
        let base = baseDir.standardizedFileURL
        let basePath = base.path.hasSuffix("/") ? base.path : base.path + "/"
        // The candidate must live strictly under the base directory.
        guard candidate.path.hasPrefix(basePath) || candidate.path == base.path else { return nil }
        return candidate
    }

    /// Sums uncompressed sizes and rejects archives that would explode past caps.
    /// Returns the validated list of `(entry, destURL)` tuples ready for extraction,
    /// or throws `DBServerError.zipBombDetected` on cap violation.
    private func validatedEntries(of archive: Archive, targetDir: URL) throws -> [(Entry, URL)] {
        var totalBytes: UInt64 = 0
        var count = 0
        var result: [(Entry, URL)] = []
        for entry in archive {
            // Skip directory entries — parent dirs are created during file extraction.
            if entry.type == .directory { continue }
            count += 1
            if count > DBServer.maxExtractEntries { throw DBServerError.zipBombDetected }
            totalBytes = totalBytes &+ UInt64(entry.uncompressedSize)
            if totalBytes > DBServer.maxExtractTotalBytes { throw DBServerError.zipBombDetected }
            if entry.compressedSize > 0 {
                let ratio = Double(entry.uncompressedSize) / Double(entry.compressedSize)
                if ratio > DBServer.maxCompressionRatio { throw DBServerError.zipBombDetected }
            }
            guard let destURL = safeDestination(forEntryPath: entry.path, in: targetDir) else {
                throw DBServerError.unsafeZipEntry(entry.path)
            }
            result.append((entry, destURL))
        }
        return result
    }

    /// Writes `data` to `url` with iOS complete file protection when possible.
    private func writeProtected(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: [.atomic, .completeFileProtection])
    }

    /// Unzips all entries from source into targetDir and returns their URLs.
    /// Safe: validates each entry against zip-slip and zip-bomb caps.
    private func unzipReturningFiles(source: URL, targetDir: URL) throws -> [URL] {
        let archive = try Archive(url: source, accessMode: .read)
        let validated = try validatedEntries(of: archive, targetDir: targetDir)
        var results: [URL] = []
        for (entry, destURL) in validated {
            try? FileManager.default.createDirectory(
                at: destURL.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            try archive.extractChecked(entry, to: destURL)
            // Apply complete file protection after extraction
            // (ZIPFoundation does not set protection attributes itself).
            try? FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.complete], ofItemAtPath: destURL.path)
            results.append(destURL)
        }
        return results
    }

    // MARK: - IM Config Proxies

    func getAllImConfigs() throws -> [ImConfig] {
        guard let src = imConfigSource else { throw DBServerError.datasourceUnavailable }
        return try src.getAllImConfigs()
    }

    func getImConfig(_ imCode: String, _ field: String) -> String {
        imConfigSource?.getImConfig(imCode, field) ?? ""
    }

    func getImConfigList(_ code: String?, _ configEntry: String?) -> [LimeImConfigRow] {
        imConfigSource?.getImConfigList(code, configEntry) ?? []
    }

    func setImConfig(_ imCode: String, _ field: String, _ value: String) {
        mutateAndPublishColdMetadata { datasource in
            datasource.setImConfig(imCode, field, value)
        }
    }

    /// LIME DB 105 IM-load-time fallback: backfills `imkeys`/`imkeynames` for a single
    /// standard table if missing, scoped to `table`. Opens its own write (not nested), so
    /// it is safe to call from a host-app (Settings) context such as
    /// `SetupImController.exportIMAsText`. No-op when the table already has metadata.
    /// Host-only by construction — never call this from the keyboard extension.
    func ensureStandardIMKeyMetadata(_ table: String) {
        datasource?.ensureStandardIMKeyMetadata(forTable: table)
    }

    func updateIMEnabled(imName: String, enabled: Bool) {
        mutateAndPublishColdMetadata { datasource in
            datasource.updateIMEnabled(imName: imName, enabled: enabled)
        }
    }

    func updateIMSortOrder(id: Int64, sortOrder: Int) throws {
        guard let ds = datasource else { throw DBServerError.datasourceUnavailable }
        try ds.updateIMSortOrder(id: id, sortOrder: sortOrder)
    }

    func getKeyboardConfigList() -> [KeyboardConfig]? {
        datasource?.getKeyboardConfigList()
    }

    func setImConfigKeyboard(_ imCode: String, _ keyboard: KeyboardConfig) {
        mutateAndPublishColdMetadata { datasource in
            datasource.setImConfigKeyboard(imCode, keyboard)
        }
    }

    // MARK: - Record CRUD Proxies

    func getRecordList(_ table: String, _ query: String?, searchByCode: Bool,
                       _ maxResult: Int, _ offset: Int) -> [LimeRecord] {
        datasource?.getRecordList(table, query, searchByCode: searchByCode,
                                  maxResult, offset) ?? []
    }

    func countRecords(_ table: String, _ whereClause: String?,
                      _ whereArgs: [String]?) -> Int {
        datasource?.countRecords(table, whereClause, whereArgs) ?? 0
    }

    @discardableResult
    func addRecord(_ table: String, _ values: [String: Any?]) -> Int64 {
        datasource?.addRecord(table, values) ?? -1
    }

    @discardableResult
    func updateRecord(_ table: String, _ values: [String: Any?],
                      _ whereClause: String?, _ whereArgs: [String]?) -> Int {
        datasource?.updateRecord(table, values, whereClause, whereArgs) ?? 0
    }

    @discardableResult
    func deleteRecord(_ table: String, _ whereClause: String?,
                      _ whereArgs: [String]?) -> Int {
        datasource?.deleteRecord(table, whereClause, whereArgs) ?? 0
    }

    // MARK: - SearchServer factory

    /// Returns a SearchServer backed by the process-local SharedDatabase owner.
    /// The provider re-reads the current LimeDB on every query, so a Settings-side
    /// close/reopen can replace the queue without rebuilding SearchServer.
    func makeSearchServer() -> SearchServer? {
        guard let initialDatasource = datasource else { return nil }
        let database = self.database
        return SearchServer(dbProvider: { database.current() ?? initialDatasource })
    }

    // MARK: - Keyboard Runtime Bootstrap

    /// - Parameter forceReopen: When true, discards the cached `datasource` and
    ///   rebuilds it against the on-disk `lime.db` before reading IM configs. The
    ///   keyboard extension passes `true` after a Settings-app restore (#86) so the
    ///   stale GRDB queue bound to the pre-restore inode is replaced and IM reads
    ///   see the restored data instead of returning zero IMs.
    /// Ensure the hot DB file exists (seeded from the bundle when missing) WITHOUT
    /// building or seeding a `SearchServer`. The keyboard's per-appearance sync scan uses
    /// this so a no-op appearance never rebuilds the runtime or reseeds the shared
    /// `LimeDB.currentTableName` — which would clobber the active keyboard's query table
    /// (§1.7 Rule 1). `scanAndApply` opens its own connections; it only needs the file.
    func ensureDatabaseFileReady() throws {
        _ = try database.ensureDatabaseFile()
    }

    func prepareKeyboardRuntimeDatabase(forceReopen: Bool = false) throws -> KeyboardRuntimeContext {
        _ = try database.ensureDatabaseFile()

        if forceReopen { reopenDatabaseFromDisk() }

        guard let ds = datasource else { throw DBServerError.datasourceUnavailable }
        // No phonetic auto-seed: aligning with Android, the bundled default DB ships
        // empty IM tables and no phonetic side-file. Restore-to-default => empty IM list.
        importRelatedIfNeeded()

        // §1.5: the IM set comes from `imConfigSource` — on the keyboard the published
        // `im.json` (a fresh file read), on the app the cold `im` table. There is no second
        // in-hot copy to drift, which is what structurally closes the "installed-first IM
        // disappears" bug class.
        let allIMs = (try? imConfigSource?.getAllImConfigs()) ?? []
        // The activated IM list (the keyboard's IM picker) is built ONLY from the
        // enabled `im` rows — matching Android buildActivatedIMList(). The legacy
        // `keyboard_state` offset map is NOT used as a filter: it holds row offsets
        // captured against the APP's cold-DB ordering, applied to the keyboard's HOT-DB
        // ordering, so after a restore or a cross-process sync those offsets resolve the
        // WRONG (or zero) IMs and can DROP an otherwise-present, enabled IM from the
        // picker (#86 family — the "phonetic installed first disappears after installing
        // dayi / cj" bug). Cold's enabled state is authoritative (it IS `im.json`), so the
        // enabled flags alone are the correct, cross-process-safe source. An empty list is
        // intentional after restore-to-default: the keyboard then runs English-only
        // (initOnStartInput uses the English layout when activatedIMs.isEmpty).
        // ponytail: no per-IM `tableHasData` guard — parity with the prior picker (enabled
        // filter only); add it (§1.5 "picker alignment") if content-vs-im.json skew is seen
        // on device (content applies before the picker in the same scan, so the window is nil).
        let activated = allIMs.filter { $0.enabled }

        // `initialIM` only seeds the SearchServer's internal table pointer; when
        // `activated` is empty it is never surfaced (keyboard is English-only).
        let firstNick = activated.first?.tableNick
            ?? allIMs.first(where: { $0.enabled })?.tableNick
            ?? "phonetic"
        let initialIM = firstNick.isEmpty ? "phonetic" : firstNick
        let database = self.database
        let searchServer = SearchServer(dbProvider: { database.current() ?? ds })
        let capabilities = searchServer.detectIMCapabilities(tableName: initialIM)
        searchServer.setTableName(initialIM,
                                  hasNumberMapping: capabilities.hasNumber,
                                  hasSymbolMapping: capabilities.hasSymbol)
        return KeyboardRuntimeContext(searchServer: searchServer,
                                      activatedIMs: activated,
                                      initialIM: initialIM,
                                      capabilities: capabilities)
    }

    private func copyBundledDatabase(to destinationURL: URL) throws {
        try database.copyBundledDatabase(to: destinationURL)
    }

    /// Gives the related words of a new LIME to the database of the app, and then to the keyboard. If the app stops
    /// before the second step, its next start publishes them. The start of the app also publishes, so one waits for the other.
    func updateRelatedIfNeeded() throws {
        // The language model replaces the supplied pairs.
        guard !SuppliedDatabase.hasModel, !database.tracksHotLearning, let defaultDatabaseURL else { return }
        try database.withPublication { ds in
            if try ds.updateSuppliedRelated(from: defaultDatabaseURL) { try publishPendingEditorChanges() }
        }
    }

    private func importRelatedIfNeeded() {
        // With the model, the table has only the pairs of the user, and it can be empty.
        guard !SuppliedDatabase.hasModel, !tableHasData("related"), let sourceURL = SuppliedDatabase.url else { return }
        // During a takeover the connection is closed, and the table only looks empty.
        guard database.alone({ !tableHasData("related") }) else { return }
        do {
            try importDbRelated(sourcedb: sourceURL)
        } catch {
            NSLog("DBServer default related words failed: \(error)")
        }
    }

    // MARK: - Related Proxies

    func getRelated(_ pword: String?, _ maximum: Int, _ offset: Int) -> [Related] {
        datasource?.getRelated(pword, maximum, offset) ?? []
    }

    func searchRelatedForManagement(_ query: String?, _ maximum: Int, _ offset: Int) -> [Related] {
        datasource?.searchRelatedForManagement(query, maximum, offset) ?? []
    }

    func countRelatedForManagement(_ query: String?) -> Int {
        datasource?.countRelatedForManagement(query) ?? 0
    }

    // MARK: - Validation Proxy

    func isValidTableName(_ name: String?) -> Bool {
        datasource?.isValidTableName(name) ?? false
    }

    // MARK: - Import / Export Proxies

    func importFromAttachedDB(sourcePath: String, tableName: String, publish: Bool = true) throws {
        try performTableLifecycleMutation(.replaceFromStaging(table: tableName,
                                                              stagingDatabaseURL: URL(fileURLWithPath: sourcePath),
                                                              sourceTable: nil,
                                                              preserveLearning: false,
                                                              publishImmediately: publish))
    }

    @discardableResult
    func restoreUserRecords(_ tableName: String) throws -> Int {
        guard let ds = datasource else { throw DBServerError.datasourceUnavailable }
        let restoredCount = ds.restoreUserRecords(tableName)
        if restoredCount > 0 {
            try markTableChangedAndPublish(tableName)
        }
        return restoredCount
    }

    func importTxtFile(at path: String, tableName: String,
                       publish: Bool = true,
                       preserveLearning: Bool = false,
                       progress: ((Int) -> Void)?) throws {
        let stagingURL = try stageTextImport(at: path, tableName: tableName, progress: progress)
        defer { removeTemporaryItem(at: stagingURL.deletingLastPathComponent()) }
        try performTableLifecycleMutation(.replaceFromStaging(table: tableName,
                                                              stagingDatabaseURL: stagingURL,
                                                              sourceTable: tableName,
                                                              preserveLearning: preserveLearning,
                                                              publishImmediately: publish))
    }

    func exportDB(to destPath: String) throws {
        guard let ds = datasource else { throw DBServerError.datasourceUnavailable }
        try ds.exportDB(to: destPath)
    }

    func tableHasData(_ name: String) -> Bool {
        datasource?.tableHasData(name) ?? false
    }

    /// The table has the phrases of 注音連打. A user does not teach so many.
    func hasSuppliedPhrases(_ table: String) -> Bool { datasource?.hasPhrases(table, moreThan: 10_000) ?? false }

    /// The database of an import archive. With several, or in a full backup, nobody knows which one is meant.
    static func singleImportDatabase(in paths: [String]) throws -> String {
        let files = paths.filter { !($0 as NSString).lastPathComponent.hasPrefix("._") } // written by macOS
        let databases = files.filter { ["db", "limedb"].contains(($0 as NSString).pathExtension.lowercased()) }
        let isBackup = files.contains {
            ($0 as NSString).lastPathComponent == sharedPrefsBackupName || $0.hasSuffix(preferenceManifestPath)
        }
        guard databases.count == 1, !isBackup else { throw DBServerError.notOneImportDatabase }
        return databases[0]
    }

    func importFromZip(at zipURL: URL, tableName: String) throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lime-import-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { removeTemporaryItem(at: tempDir) }
        let files = try unzipReturningFiles(source: zipURL, targetDir: tempDir)
        let path = try Self.singleImportDatabase(in: files.map(\.path))
        let dbURL = URL(fileURLWithPath: path)
        try performTableLifecycleMutation(.replaceFromStaging(table: tableName,
                                                              stagingDatabaseURL: dbURL,
                                                              sourceTable: nil,
                                                              preserveLearning: false,
                                                              publishImmediately: true))
    }

    func registerIM(imName: String, tableName: String, label: String, keyboardId: String) throws {
        guard let ds = datasource else { throw DBServerError.datasourceUnavailable }
        try ds.registerIM(imName: imName, tableName: tableName, label: label, keyboardId: keyboardId)
        // §1.5: `im` registration is metadata. Table contents, fences, lifecycle intents, and
        // revisions are owned by performTableLifecycleMutation.
        try publishColdSnapshot()
    }

    func seedCustomIM() throws {
        guard let ds = datasource else { throw DBServerError.datasourceUnavailable }
        try ds.seedCustomIM()
    }

    private func stageTextImport(at path: String,
                                 tableName: String,
                                 progress: ((Int) -> Void)?) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lime-text-import-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stagingURL = dir.appendingPathComponent("staging.db")
        do {
            let staging = try LimeDB(path: stagingURL.path)
            try staging.importTxtFile(at: path, tableName: tableName, progress: progress)
            try staging.closeForReplacement()
            return stagingURL
        } catch {
            removeTemporaryItem(at: dir)
            throw error
        }
    }

    private func removeTemporaryItem(at url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            NSLog("DBServer temporary cleanup failed for \(url.path): \(error)")
        }
    }

    private static func fileSizeBytes(at url: URL) -> Int64 {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? NSNumber else {
            return 0
        }
        return size.int64Value
    }
}

extension Archive {
    /// `extract` of the library returns the checksum, but does not compare it.
    func extractChecked(_ entry: Entry, to url: URL) throws {
        let checksum: CRC32
        do {
            checksum = try extract(entry, to: url)
        } catch let error where error is CocoaError || error is Data.DataError {
            throw DBServerError.forUser(error)
        } catch { // The error of damaged packed data is internal in the library.
            throw DBServerError.damagedArchive
        }
        guard checksum == entry.checksum else { throw DBServerError.damagedArchive }
    }
}

// MARK: - DBServerError
enum DBServerError: Error {
    case datasourceUnavailable
    case bundledDatabaseMissing
    case archiveCreationFailed
    case fileNotFound(String)
    case emptyRestoreFile(String)
    case invalidRestoreSource(String)
    case invalidRestoreArchive(String)
    case missingDatabaseInRestoreArchive
    case severalDatabasesInRestoreArchive
    case noSafetyCopy(String)
    case damagedArchive
    case unusableBackup(String)
    case backupIsNewer
    case writeFailed
    case invalidRelatedFile
    case notOneImportDatabase
    case notUTF8(line: Int)
    case databaseBusy
    case restoredButNotPublished
    case repairNeedsSpace
    case repairNeedsTime
    case repairNeedsBackup
    case unsafeZipEntry(String)       // SEC: zip-slip rejected entry path
    case zipBombDetected              // SEC: archive exceeded size/count/ratio cap
    case securityScopedAccessDenied   // SEC: couldn't start security-scoped resource
    case invalidEditorMutation(String)
    case duplicateLogicalKey(String)
    case recordNotFound(String)
    case invalidStagingDatabase(String)
    case retryableEditorBaseline(String)
}

extension DBServerError {
    /// The errors of the ZIP library and of a full disk have no text that helps the user.
    static func forUser(_ error: Error) -> Error {
        switch error {
        case Data.DataError.unwritableFile, CocoaError.fileWriteOutOfSpace, POSIXError.ENOSPC:
            return DBServerError.writeFailed
        case is Data.DataError, is Archive.ArchiveError:
            return DBServerError.damagedArchive
        default:
            return error
        }
    }

    /// Why LIME could not put its old data back.
    static func forRepair(_ error: Error) -> DBServerError {
        if case DBServerError.repairNeedsBackup = error { return .repairNeedsBackup }
        if case DBServerError.writeFailed = forUser(error) { return .repairNeedsSpace }
        return (error as? DatabaseError)?.resultCode == .SQLITE_FULL ? .repairNeedsSpace : .repairNeedsTime
    }
}

extension DBServerError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .datasourceUnavailable:
            return "資料庫尚未開啟"
        case .bundledDatabaseMissing:
            return "找不到預設資料庫"
        case .archiveCreationFailed:
            return "無法建立備份壓縮檔"
        case .fileNotFound(let path):
            return "找不到檔案：\(path)"
        case .emptyRestoreFile:
            return "備份檔是空的"
        case .invalidRestoreSource(let message):
            return message
        case .invalidRestoreArchive:
            return "備份檔格式不正確"
        case .missingDatabaseInRestoreArchive:
            return "備份檔內找不到 lime.db"
        case .severalDatabasesInRestoreArchive:
            return "無法還原：檔案內有兩個以上的 lime.db，無法確定要還原哪一個。原有資料沒有變更。"
        case .noSafetyCopy(let cause):
            return "無法建立安全備份（\(cause)），沒有進行還原。原有資料沒有變更。"
        case .damagedArchive:
            return "檔案已毀損或不完整。原有資料沒有變更。"
        case .unusableBackup:
            return "檔案毀損、不完整，或不是萊姆輸入法的備份檔。原有資料沒有變更。"
        case .backupIsNewer:
            return "備份檔來自較新版本，請先更新 LIME。原有資料沒有變更。"
        case .notOneImportDatabase:
            return "壓縮檔內必須只有一個字根資料庫。如果是備份檔，請使用「還原」。原有資料沒有變更。"
        case .notUTF8(let line):
            return "檔案不是 UTF-8 編碼（第 \(line) 行）。原有資料沒有變更。"
        case .invalidRelatedFile:
            return "檔案毀損，或不是關聯字庫。原有資料沒有變更。"
        case .writeFailed:
            return "請確認儲存空間足夠後再試一次。原有資料沒有變更。"
        case .databaseBusy:
            return "資料庫使用中，請稍後再試。原有資料沒有變更。"
        case .restoredButNotPublished:
            return "資料已還原，但還無法交給鍵盤。請確認儲存空間足夠，再重新開啟萊姆。"
        case .repairNeedsSpace:
            return "儲存空間不足，萊姆無法開啟資料庫。請先清出空間，再重新開啟萊姆。鍵盤的資料都還在。"
        case .repairNeedsTime:
            return "資料庫暫時無法開啟，請稍後再試。鍵盤的資料都還在。"
        case .repairNeedsBackup:
            return "先前還原的檔案不是萊姆的備份。請到「資料庫」頁還原備份或預設資料庫。還原前，鍵盤的資料都還在。"
        case .unsafeZipEntry:
            return "備份檔包含不安全的路徑"
        case .zipBombDetected:
            return "備份檔過大或壓縮格式異常"
        case .securityScopedAccessDenied:
            return "無法取得檔案存取權限"
        case .invalidEditorMutation(let message):
            return message
        case .duplicateLogicalKey:
            return "資料已存在"
        case .recordNotFound:
            return "這筆資料已被更動，所以沒有儲存。請確認清單後再試一次。"
        case .invalidStagingDatabase:
            return "匯入檔格式不正確"
        case .retryableEditorBaseline(let message):
            return "同步基準建立失敗：\(message)"
        }
    }
}

// MARK: - Test hook
extension DBServer {
    // Test hook — do not use in production code
    var _datasourceForTesting: LimeDB? { datasource }
}

/// The tables that go with 行列 and 注音: 簡碼, 特別碼, the phrases of 行列, and the symbols of 注音 (issue 443). The files of LIME 7
/// have them, with their information in `extra_im`. The statements are those of `desktop.sql` of lime-core.
enum SuppliedInputTables {
    static let names = ["array": ["array_shortcode", "array_special", "array_phrase"], "phonetic": ["phonetic_symbol"]]

    /// Copies the tables of the file `source` that go with `table` into the database at `path`. A table with rows that LIME
    /// did not supply is from the user and stays.
    static func copy(from source: URL, table: String, into path: String) throws {
        guard let extras = names[table] else { return }
        var readOnly = Configuration()
        readOnly.readonly = true
        let file = try DatabaseQueue(path: source.path, configuration: readOnly)
        defer { try? file.close() }
        let found: [(table: String, rows: [Row], info: [Row])] = try file.read { db in
            guard try db.tableExists("extra_im") else { return [] }
            return try extras.filter { try db.tableExists($0) }.map { extra in
                (extra, try Row.fetchAll(db, sql: "SELECT code, position, word FROM \(extra) ORDER BY _id"),
                 try Row.fetchAll(db, sql: "SELECT code, title, desc FROM extra_im WHERE code = ?", arguments: [extra]))
            }
        }
        guard !found.isEmpty else { return }
        var configuration = Configuration()
        configuration.busyMode = .timeout(5)
        let live = try DatabaseQueue(path: path, configuration: configuration)
        defer { try? live.close() }
        try live.write { db in
            for (extra, rows, info) in found {
                if try db.tableExists(extra) {
                    let version = "lime-core-" + (extra == "phonetic_symbol" ? "phonetic-symbol-" : "array-") + "*"
                    let ofUser = try Bool.fetchOne(db, sql: """
                        SELECT EXISTS(SELECT 1 FROM \(extra)) AND NOT EXISTS(SELECT 1 FROM im WHERE code = ? AND title = 'version'
                        AND desc GLOB ? AND desc NOT GLOB '*-lime')
                        """, arguments: [extra, version]) == true
                    if ofUser { continue }
                    // An empty table of an old version has no column position.
                    if try !db.columns(in: extra).contains(where: { $0.name == "position" }) { try db.execute(sql: "DROP TABLE \(extra)") }
                }
                try db.execute(sql: "CREATE TABLE IF NOT EXISTS \(extra)(_id INTEGER PRIMARY KEY AUTOINCREMENT, code text, position integer, word text)")
                try db.execute(sql: "DELETE FROM \(extra)")
                for row in rows {
                    try db.execute(sql: "INSERT INTO \(extra)(code, position, word) VALUES (?, ?, ?)",
                                   arguments: [row["code"] as String?, row["position"] as Int?, row["word"] as String?])
                }
                try db.execute(sql: "CREATE UNIQUE INDEX IF NOT EXISTS \(extra)_idx_code ON \(extra)(code, position)")
                try db.execute(sql: "CREATE INDEX IF NOT EXISTS \(extra)_idx_word ON \(extra)(word)")
                try db.execute(sql: "DELETE FROM im WHERE code = ?", arguments: [extra])
                for row in info {
                    try db.execute(sql: "INSERT INTO im (code, title, desc) VALUES (?, ?, ?)",
                                   arguments: [row["code"] as String?, row["title"] as String?, row["desc"] as String?])
                }
            }
        }
    }
}
