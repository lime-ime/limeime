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

import Darwin
import Foundation
import GRDB

final class SyncDatabaseConnection {
    private let queue: DatabaseQueue
    private var isClosed = false

    init(databaseURL: URL, busyTimeoutMilliseconds: Int = 5_000) throws {
        try FileManager.default.createDirectory(at: databaseURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        var config = Configuration()
        // A transaction that reads first and writes later does not wait for another writer:
        // SQLite ends it at once with "database is locked". Taking the write lock at the start
        // makes it wait for up to busy_timeout.
        config.defaultTransactionKind = .immediate
        config.prepareDatabase { db in
            try db.execute(sql: "PRAGMA busy_timeout = \(busyTimeoutMilliseconds)")
        }
        queue = try DatabaseQueue(path: databaseURL.path, configuration: config)
    }

    deinit {
        try? close()
    }

    /// Issue #209: release every lock and attachment this connection owns at a point the
    /// caller chooses, instead of whenever the last reference happens to be dropped. The
    /// cross-process editor-refresh handshake must be able to prove cold is free BEFORE it
    /// publishes a receipt. Idempotent — `deinit` closes too.
    func close() throws {
        guard !isClosed else { return }
        try queue.close()
        isClosed = true
    }

    func read<T>(_ body: (Database) throws -> T) throws -> T {
        try queue.read(body)
    }

    func write<T>(_ body: (Database) throws -> T) throws -> T {
        try queue.write(body)
    }

    func writeWithoutTransaction<T>(_ body: (Database) throws -> T) throws -> T {
        try queue.writeWithoutTransaction(body)
    }

    func busyTimeoutMilliseconds() throws -> Int {
        try read { db in
            try Int.fetchOne(db, sql: "PRAGMA busy_timeout") ?? 0
        }
    }
}

/// Closes a file only when no other thread works with it. A thread that comes later waits for the new file.
final class FileGate {
    private let condition = NSCondition()
    private var users = 0
    private var isClosed = false
    /// How deep a thread is inside `use`
    private let key = "org.limeime.FileGate.\(UUID().uuidString)"

    /// Then this thread must not close it.
    var isUsedByThisThread: Bool { Thread.current.threadDictionary[key] != nil }

    func use<T>(_ work: () throws -> T) rethrows -> T {
        try use(waits: true, work)!
    }

    /// Nil at once if the file is closed now
    func useNow<T>(_ work: () throws -> T) rethrows -> T? {
        try use(waits: false, work)
    }

    private func use<T>(waits: Bool, _ work: () throws -> T) rethrows -> T? {
        let thread = Thread.current.threadDictionary
        let depth = thread[key] as? Int ?? 0
        if depth == 0 {
            condition.lock()
            while isClosed {
                guard waits else {
                    condition.unlock()
                    return nil
                }
                condition.wait()
            }
            users += 1
            condition.unlock()
        }
        // A use inside a use must not wait, or both would wait for each other.
        thread[key] = depth + 1
        defer {
            thread[key] = depth == 0 ? nil : depth
            if depth == 0 {
                condition.lock()
                users -= 1
                condition.broadcast()
                condition.unlock()
            }
        }
        return try work()
    }

    func whileClosed<T>(_ work: () throws -> T) rethrows -> T {
        condition.lock()
        // Only then it closes, so a long publication never stops the ones who type.
        while isClosed || users > 0 { condition.wait() }
        isClosed = true
        condition.unlock()
        defer {
            condition.lock()
            isClosed = false
            condition.broadcast()
            condition.unlock()
        }
        return try work()
    }
}

/// The connection of `LimeDB`. Its file can be replaced while `LimeDB` stays in use, so a word that the user picks at
/// this moment goes into the new file.
final class ReplaceableDatabaseQueue {
    let gate = FileGate()
    let path: String
    private let open: () throws -> DatabaseQueue
    private var queue: DatabaseQueue
    /// Only on the queue
    private var schemaVersion: Int?
    /// Before it closes the file. Nobody else uses the file then, and nobody can start.
    var onClose: () -> Void = {}
    /// After each write, also after a failed one.
    var onWrite: (Change) -> Void = { _ in }

    /// What a write can do to the tables of the input methods
    enum Change {
        case none, scores, rows
    }

    init(open: @escaping () throws -> DatabaseQueue) throws {
        self.open = open
        queue = try open()
        path = queue.path
    }

    func read<T>(_ value: (Database) throws -> T) throws -> T {
        try gate.use { try queue.read { try value(present($0)) } }
    }

    /// GRDB remembers the tables of a `DatabaseQueue`, and forgets them only after a change of this connection. But lime-core, the first
    /// start and the sync make tables with their own connections.
    private func present(_ db: Database) throws -> Database {
        let version = try Int.fetchOne(db, sql: "PRAGMA schema_version")
        if version != schemaVersion {
            db.clearSchemaCache()
            schemaVersion = version
        }
        return db
    }

    /// Nil if the file is closed now, or if a write needs longer than this. It waits for the end of a read that has started.
    func readNow<T>(within seconds: TimeInterval, _ value: @escaping (Database) throws -> T) throws -> T? {
        try gate.useNow {
            let turn = Turn<T>()
            // Not `asyncRead`: if the database is closed or has an error at its start, GRDB 6 ends a read that never began, and stops the process.
            queue.asyncWriteWithoutTransaction { db in
                turn.run {
                    try db.readOnly {
                        var result: T?
                        try db.inTransaction(.deferred) {
                            result = try value(self.present(db))
                            return .commit
                        }
                        return result!
                    }
                }
            }
            return try turn.wait(seconds)?.get()
        } ?? nil
    }

    private final class Turn<T> {
        private let condition = NSCondition()
        private var hasStarted = false, isTooLate = false
        private var result: Result<T, Error>?

        func run(_ work: () throws -> T) {
            condition.lock()
            hasStarted = true
            let isWanted = !isTooLate
            condition.unlock()
            guard isWanted else { return }
            let result = Result { try work() }
            condition.lock()
            self.result = result
            condition.broadcast()
            condition.unlock()
        }

        func wait(_ seconds: TimeInterval) -> Result<T, Error>? {
            let end = Date().addingTimeInterval(seconds)
            condition.lock()
            defer { condition.unlock() }
            while result == nil {
                if hasStarted {
                    condition.wait()
                } else if !condition.wait(until: end), !hasStarted {
                    isTooLate = true
                    return nil
                }
            }
            return result
        }
    }

    func write<T>(_ change: Change = .rows, _ updates: (Database) throws -> T) throws -> T {
        defer { onWrite(change) }
        return try gate.use { try queue.write { try updates(present($0)) } }
    }

    func writeWithoutTransaction<T>(_ updates: (Database) throws -> T) throws -> T {
        defer { onWrite(.rows) }
        return try gate.use { try queue.writeWithoutTransaction { try updates(present($0)) } }
    }

    func close() throws {
        let work = {
            self.onClose()
            try self.queue.close()
        }
        // Inside a use, the gate would wait for this thread itself.
        if gate.isUsedByThisThread { try work() } else { try gate.whileClosed(work) }
    }

    /// Closes the connection, runs the work, and opens it again in every case.
    func whileClosed(_ work: () throws -> Void) throws {
        try gate.whileClosed {
            onClose()
            try queue.close()
            let result = Result { try work() }
            queue = try open()
            try result.get()
        }
    }
}

/// A lock between processes, on a file that has no other use. iOS takes it away if the process ends.
final class ProcessLock {
    private let descriptor: Int32

    init(_ file: URL) throws {
        descriptor = Darwin.open(file.path, O_CREAT | O_RDWR | O_CLOEXEC, mode_t(S_IRUSR | S_IWUSR))
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    deinit { Darwin.close(descriptor) }

    /// False if another process has it now
    func take() -> Bool {
        flock(descriptor, LOCK_EX | LOCK_NB) == 0
    }

    func unlock() { _ = flock(descriptor, LOCK_UN) }
}

final class SyncMetaStore {
    static let epochUUIDKey = "epoch_uuid"
    static let generationKey = "generation"
    /// Hot-side record of the cold epoch_uuid hot has applied. DECOUPLED from `epochUUIDKey`
    /// (which is hot's OWN identity — a random value at bootstrap): an install-only cold has
    /// no epoch_uuid, so comparing hot's own (bootstrap) epoch to cold's nil would falsely
    /// read "different lineage". This marker records the applied cold epoch instead (nil for
    /// an install-only lineage), so nil == nil → "converged". See TableSyncEngine.scanAndApply.
    static let appliedEpochKey = "applied_epoch"
    static let appliedGenerationKey = "applied_generation"

    private let connection: SyncDatabaseConnection

    init(databaseURL: URL, busyTimeoutMilliseconds: Int = 5_000) throws {
        connection = try SyncDatabaseConnection(databaseURL: databaseURL,
                                                busyTimeoutMilliseconds: busyTimeoutMilliseconds)
        try ensureTable()
    }

    /// Before another file takes the place of this one. An open connection to the old file gives "disk I/O error".
    func close() throws { try connection.close() }

    func value(forKey key: String) throws -> String? {
        try connection.read { db in
            try String.fetchOne(db, sql: "SELECT value FROM sync_meta WHERE key = ?",
                                arguments: [key])
        }
    }

    func setValue(_ value: String, forKey key: String) throws {
        guard Self.isAllowedKey(key) else { throw SyncMetaStoreError.unsupportedKey(key) }
        try connection.write { db in
            try db.execute(sql: """
                INSERT INTO sync_meta(key, value) VALUES (?, ?)
                ON CONFLICT(key) DO UPDATE SET value = excluded.value
                """, arguments: [key, value])
        }
    }

    func removeValue(forKey key: String) throws {
        try connection.write { db in
            try db.execute(sql: "DELETE FROM sync_meta WHERE key = ?", arguments: [key])
        }
    }

    func epochUUID() throws -> String? {
        try value(forKey: Self.epochUUIDKey)
    }

    /// For a database that must not be changed. It may have no `sync_meta`.
    static func epochUUID(in db: Database) throws -> String? {
        guard try db.tableExists("sync_meta") else { return nil }
        return try String.fetchOne(db, sql: "SELECT value FROM sync_meta WHERE key = ?", arguments: [epochUUIDKey])
    }

    @discardableResult
    func replaceEpochUUID() throws -> String {
        let uuid = UUID().uuidString
        try setValue(uuid, forKey: Self.epochUUIDKey)
        return uuid
    }

    func generation() throws -> Int {
        try intValue(forKey: Self.generationKey)
    }

    func appliedEpoch() throws -> String? {
        try value(forKey: Self.appliedEpochKey)
    }

    func setAppliedEpoch(_ epoch: String) throws {
        try setValue(epoch, forKey: Self.appliedEpochKey)
    }

    func appliedGeneration() throws -> Int {
        try intValue(forKey: Self.appliedGenerationKey)
    }

    func setAppliedGeneration(_ generation: Int) throws {
        try setValue(String(generation), forKey: Self.appliedGenerationKey)
    }

    @discardableResult
    func bumpGeneration() throws -> Int {
        try bumpCounter(forKey: Self.generationKey)
    }

    func revision(forTable table: String) throws -> Int {
        try intValue(forKey: Self.revisionKey(forTable: table))
    }

    @discardableResult
    func bumpRevision(forTable table: String) throws -> Int {
        try bumpCounter(forKey: Self.revisionKey(forTable: table))
    }

    private func ensureTable() throws {
        // Only opening the store must not wait for another writer.
        guard try !connection.read({ try $0.tableExists("sync_meta") }) else { return }
        try connection.write { db in
            try db.execute(sql: """
                CREATE TABLE IF NOT EXISTS sync_meta (
                    key TEXT PRIMARY KEY,
                    value TEXT
                )
                """)
        }
    }

    private func intValue(forKey key: String) throws -> Int {
        guard let raw = try value(forKey: key), let value = Int(raw) else { return 0 }
        return value
    }

    private func bumpCounter(forKey key: String) throws -> Int {
        try connection.write { db in
            let raw = try String.fetchOne(db, sql: "SELECT value FROM sync_meta WHERE key = ?",
                                          arguments: [key])
            let next = (raw.flatMap(Int.init) ?? 0) + 1
            try db.execute(sql: """
                INSERT INTO sync_meta(key, value) VALUES (?, ?)
                ON CONFLICT(key) DO UPDATE SET value = excluded.value
                """, arguments: [key, String(next)])
            return next
        }
    }

    private static func revisionKey(forTable table: String) -> String {
        "rev:\(table)"
    }

    private static func isAllowedKey(_ key: String) -> Bool {
        key == epochUUIDKey
            || key == generationKey
            || key == appliedEpochKey
            || key == appliedGenerationKey
            || key.hasPrefix("rev:")
    }
}

enum SyncMetaStoreError: Error {
    case unsupportedKey(String)
}

struct SyncDatabaseLocator {
    static let databaseName = "lime.db"
    let appGroupDirectory: URL
    let applicationSupportDirectory: URL

    var coldDatabaseURL: URL {
        appGroupDirectory.appendingPathComponent(Self.databaseName)
    }

    var hotDatabaseURL: URL {
        applicationSupportDirectory
            .appendingPathComponent("LimeIME", isDirectory: true)
            .appendingPathComponent(Self.databaseName)
    }

    static func production() -> SyncDatabaseLocator {
        SyncDatabaseLocator(
            appGroupDirectory: appGroupDirectory() ?? fallbackDirectory(),
            applicationSupportDirectory: applicationSupportDirectory())
    }

    static func appGroupDirectory() -> URL? {
        FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: LIMEPreferenceManager.suiteName)
    }

    static func applicationSupportDirectory() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory,
                                 in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
    }

    static func isKeyboardExtension(bundle: Bundle = .main) -> Bool {
        bundle.bundleURL.pathExtension == "appex"
            || bundle.bundleIdentifier?.hasSuffix(".keyboard") == true
    }

    static func liveDatabaseDirectory() -> URL {
        let locator = production()
        return isKeyboardExtension()
            ? locator.hotDatabaseURL.deletingLastPathComponent()
            : locator.coldDatabaseURL.deletingLastPathComponent()
    }

    private static func fallbackDirectory() -> URL {
        applicationSupportDirectory().appendingPathComponent("LimeIME", isDirectory: true)
    }
}

/// The keyboard reads the database of the app, also without Full Access. Then it can neither lock the file nor write beside it, and SQLite
/// needs both for a database with a WAL. So the keyboard clones the file and its WAL into its own folder for the time of one exchange.
/// APFS shares the blocks, so this needs no space and almost no time.
enum AppDatabase {
    /// Two equal states mean that nothing changed in between. A checkpoint starts the WAL again with other numbers in its header.
    struct State: Equatable {
        private let file: Int, date: Date, size: Int, log: Data, logSize: Int

        init?(_ url: URL) {
            let fm = FileManager.default
            guard let main = try? fm.attributesOfItem(atPath: url.path), let file = main[.systemFileNumber] as? Int,
                  let date = main[.modificationDate] as? Date, let size = main[.size] as? Int,
                  !fm.fileExists(atPath: url.path + "-journal") else { return nil } // A rollback journal: the file is not complete.
            (self.file, self.date, self.size) = (file, date, size)
            let handle = FileHandle(forReadingAtPath: url.path + "-wal")
            defer { try? handle?.close() }
            log = (try? handle?.read(upToCount: 32)) ?? Data()
            logSize = Int((try? handle?.seekToEnd()) ?? 0)
        }

        /// The WAL can get longer during the copy. The new end is a complete commit, or SQLite ignores it.
        fileprivate func hasSameStart(as other: State) -> Bool {
            file == other.file && date == other.date && size == other.size && (log == other.log || log.isEmpty)
        }
    }

    private static let folder = "app-database-", tries = 5

    /// - Parameter work: gets a complete database in one file. It is gone after the call.
    /// - Returns: nil if the app has no database yet. It throws `databaseBusy` if the app writes all the time.
    static func withCopy<T>(_ url: URL, _ work: (URL, State) throws -> T) throws -> T? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return nil }
        removeLostCopies()
        let place = fm.temporaryDirectory.appendingPathComponent(folder + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: place, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: place) }
        let copy = place.appendingPathComponent(SyncDatabaseLocator.databaseName)
        for attempt in 1...tries {
            if attempt > 1 { Thread.sleep(forTimeInterval: 0.05) }
            guard let before = State(url) else { continue }
            DatabaseFile.discard(copy)
            do {
                try fm.copyItem(at: url, to: copy)
                if fm.fileExists(atPath: url.path + "-wal") { try fm.copyItem(atPath: url.path + "-wal", toPath: copy.path + "-wal") }
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                continue // The app closed or replaced its database just now.
            }
            guard let after = State(url), before.hasSameStart(as: after) else { continue }
            try DatabaseFile.endOtherUse(of: copy)
            return try work(copy, before)
        }
        throw DBServerError.databaseBusy
    }

    /// iOS can end the keyboard in the middle of an exchange.
    private static func removeLostCopies() {
        let fm = FileManager.default
        let all = (try? fm.contentsOfDirectory(at: fm.temporaryDirectory, includingPropertiesForKeys: [.creationDateKey])) ?? []
        for place in all where place.lastPathComponent.hasPrefix(folder) {
            guard let date = try? place.resourceValues(forKeys: [.creationDateKey]).creationDate, -date.timeIntervalSinceNow > 3600 else { continue }
            try? fm.removeItem(at: place)
        }
    }
}

/// Checks a database file and puts it in the place of `lime.db`.
enum DatabaseFile {
    /// The version that Android and iOS share.
    static let currentVersion = 105

    /// Tests replace this to let the last step fail.
    static var rename: (_ from: String, _ to: String) -> Int32 = { Darwin.rename($0, $1) }

    /// Accepts only a complete backup of LIME that is not from a newer LIME.
    static func checkBackup(_ url: URL) throws {
        try checkDatabaseOfLime(url)
        // LIME would take it out again after the restore, see undoForeignRestore.
        guard try !isForeign(url) else { throw DBServerError.unusableBackup("the database of another app") }
    }

    private static func checkDatabaseOfLime(_ url: URL) throws {
        do {
            let connection = try SyncDatabaseConnection(databaseURL: url)
            try connection.read { db in
                try checkIntact(db)
                try checkVersion(db)
                // Only what every version of LIME had, so that no old backup is refused.
                for (table, columns) in ["related": ["pword", "cword"],
                                         "im": ["code", "title", "desc"],
                                         "keyboard": ["code"]] {
                    guard try hasColumns(columns, table: table, in: db) else {
                        throw DBServerError.unusableBackup("no usable table \(table)")
                    }
                }
                let tables = try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table'")
                guard try tables.contains(where: { try hasColumns(["code", "word"], table: $0, in: db) }) else {
                    throw DBServerError.unusableBackup("no table of an input method")
                }
            }
            try connection.close()
        } catch let error as DatabaseError {
            throw backupError(error)
        }
    }

    /// The file itself is damaged. All other errors, for example a busy database, can go away.
    static func isDamage(_ error: DatabaseError) -> Bool {
        [.SQLITE_CORRUPT, .SQLITE_NOTADB].contains(error.resultCode)
    }

    /// The file itself cannot be used. It throws for all other errors.
    static func isDamaged(_ url: URL) throws -> Bool {
        do {
            try checkIntact(url)
            return false
        } catch DBServerError.unusableBackup {
            return true
        } catch let error as DatabaseError where isDamage(error) {
            return true
        }
    }

    /// Gives a closed damaged database a free name beside it. It may have words that are nowhere else, so LIME never
    /// deletes it.
    static func putAside(_ url: URL) throws {
        var kept = url.path + ".damaged", number = 2
        while FileManager.default.fileExists(atPath: kept) {
            kept = url.path + ".damaged\(number)"
            number += 1
        }
        try FileManager.default.moveItem(atPath: url.path, toPath: kept)
        // A journal or a WAL is a part of the file, and must not go to another one.
        for suffix in ["-wal", "-journal", "-shm"] where FileManager.default.fileExists(atPath: url.path + suffix) {
            try? FileManager.default.removeItem(atPath: kept + suffix)
            try FileManager.default.moveItem(atPath: url.path + suffix, toPath: kept + suffix)
        }
        NSLog("DatabaseFile: kept a damaged file as %@", (kept as NSString).lastPathComponent)
    }

    /// Copies a damaged database to `lime.db.damaged`, with its WAL. A later one never replaces the first.
    static func keepDamaged(_ url: URL) throws {
        let fm = FileManager.default
        let kept = url.path + ".damaged"
        guard fm.fileExists(atPath: url.path), !fm.fileExists(atPath: kept) else { return }
        // The database comes last: without it, the next try starts again.
        for suffix in ["-wal", "-journal", ""] where fm.fileExists(atPath: url.path + suffix) {
            try? fm.removeItem(atPath: kept + suffix)
            try fm.copyItem(atPath: url.path + suffix, toPath: kept + suffix)
        }
    }

    /// LIME until 6.1.38 accepted the database of another app in a restore and then made its own empty tables in
    /// it. It could not publish that, unless the user then changed a setting of an input method. So the last
    /// snapshot and the keyboard usually still have the words of the user.
    /// This puts the snapshot back in its place, before LIME publishes the empty tables and the keyboard loses
    /// the words too. The other file stays beside it. The live database must be closed. If this throws, it must
    /// stay closed.
    static func undoForeignRestore(_ live: URL) throws {
        let base = live.deletingLastPathComponent()
        let snapshot = SyncPaths.oldSnapshot(base)
        let fm = FileManager.default
        guard fm.fileExists(atPath: live.path), fm.fileExists(atPath: snapshot.path), try isForeign(live) else { return }

        // The keyboard may be writing learned words, or another start may do the same just now.
        let lock = try KeyboardFlushLock.shared(baseURL: base)
        guard try lock.lock(timeout: 5) else { throw DBServerError.databaseBusy }
        defer { try? lock.unlock() }
        guard try isForeign(live) else { return }

        // Its own name, because a restore can unpack a backup at the same time.
        let copy = URL(fileURLWithPath: live.path + ".restore_tmp_undo")
        discard(copy)
        defer { discard(copy) }
        try fm.copyItem(at: snapshot, to: copy)
        do {
            try checkDatabaseOfLime(copy)
        } catch DBServerError.unusableBackup {
            throw DBServerError.repairNeedsBackup // The keyboard still has the words. It must not get the empty tables.
        }
        guard try !isForeign(copy) else { return }

        try foldIntoOneFile(live)
        var kept = live.path + ".foreign", number = 2
        // After a try that did not come to its end, the file has its second name already.
        while fm.fileExists(atPath: kept), try fileNumber(kept) != fileNumber(live.path) {
            kept = live.path + ".foreign\(number)"
            number += 1
        }
        // A second name for the same file, so that the place of the live database is never empty.
        if !fm.fileExists(atPath: kept) { try fm.linkItem(atPath: live.path, toPath: kept) }
        // Before the last step, so that the user also learns it if LIME is stopped right after it.
        try Data().write(to: foreignRestoreNotice(base))
        try replace(live, with: copy)
    }

    /// The text about a damaged database, until the user has seen it.
    static func recoveryNotice(_ base: URL) -> URL { base.appendingPathComponent("lime.db.recovered") }

    /// The keyboard does not have the recovered database yet.
    static func unpublishedRecovery(_ base: URL) -> URL { base.appendingPathComponent("lime.db.unpublished") }

    /// This file exists until the user has seen that LIME put its old data back.
    static func foreignRestoreNotice(_ base: URL) -> URL {
        base.appendingPathComponent("foreign_restore_notice")
    }

    /// The number stays the same if a file is moved. A new file has a new one.
    static func fileNumber(_ path: String) throws -> Int? {
        try FileManager.default.attributesOfItem(atPath: path)[.systemFileNumber] as? Int
    }

    /// True only if LIME itself had to make the tables that each of its databases has, in a file that began with
    /// a table of another app, and if this was never published. A busy database throws.
    static func isForeign(_ url: URL) throws -> Bool {
        let connection = try SyncDatabaseConnection(databaseURL: url)
        defer { try? connection.close() }
        do {
            return try connection.read(isForeign)
        } catch let error as DatabaseError where error.resultCode == .SQLITE_ERROR {
            // SQLite cannot look at one of the tables. That must not keep the database closed.
            NSLog("DatabaseFile cannot check \(url.lastPathComponent): \(error)")
            return false
        }
    }

    private static func isForeign(_ db: Database) throws -> Bool {
        if try hasColumns(["key", "value"], table: "sync_meta", in: db),
           try String.fetchOne(db, sql: "SELECT value FROM sync_meta WHERE key = 'editor_fence_protocol'") == "1" {
            return false
        }
        for (table, columns, statement) in [("im", ["code", "title", "desc"], LimeDB.createIm),
                                            ("keyboard", ["code"], LimeDB.createKeyboard)] {
            let sql = try String.fetchOne(db, sql: "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = ?",
                                          arguments: [table])
            let isMadeHere = sql.map(plain) == plain(statement)
            guard try isMadeHere || !hasColumns(columns, table: table, in: db) else { return false }
        }
        guard let first = try Row.fetchOne(db, sql: """
            SELECT name, sql FROM sqlite_master
            WHERE type = 'table' AND name NOT LIKE 'sqlite~_%' ESCAPE '~' AND name NOT IN ('android_metadata', 'sync_meta')
            ORDER BY rowid LIMIT 1
            """), let name = first["name"] as String? else { return false }
        // LIME never begins with a virtual table. SQLite cannot read its columns if iOS does not have the module.
        if let sql = first["sql"] as String?, sql.uppercased().hasPrefix("CREATE VIRTUAL TABLE") { return true }
        return try !["im", "keyboard", "related"].contains(name)
            && !hasColumns(["code", "word"], table: name, in: db)
    }

    /// SQLite keeps the statement as it was written, without IF NOT EXISTS.
    private static func plain(_ statement: String) -> String {
        statement.replacingOccurrences(of: "IF NOT EXISTS ", with: "").filter { !$0.isWhitespace }
    }

    /// Tells a file that cannot be used from a phone that has no space left.
    static func backupError(_ error: DatabaseError) -> DBServerError {
        [.SQLITE_FULL, .SQLITE_IOERR, .SQLITE_CANTOPEN].contains(error.resultCode)
            ? .writeFailed : .unusableBackup("\(error)")
    }

    /// Writes the WAL into the database, so that it is complete in one file, and removes the files
    /// beside it. Every other connection of this process must be closed.
    static func foldIntoOneFile(_ url: URL) throws {
        let sideFiles = ["-wal", "-shm", "-journal"].map { URL(fileURLWithPath: url.path + $0) }
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path), sideFiles.contains(where: { size($0) > 0 }) {
            let connection = try SyncDatabaseConnection(databaseURL: url)
            let busy = try connection.writeWithoutTransaction { db in
                try Int.fetchOne(db, sql: "PRAGMA wal_checkpoint(TRUNCATE)")
            }
            try connection.close()
            guard busy == 0, size(sideFiles[0]) == 0 else { throw DBServerError.databaseBusy }
        }
        for file in sideFiles where fm.fileExists(atPath: file.path) {
            try fm.removeItem(at: file)
        }
    }

    /// Makes one file of a closed database. SQLite permits this mode only if no process and no other connection has the
    /// file open, so nobody can write into it unseen.
    static func endOtherUse(of url: URL) throws {
        do {
            let connection = try SyncDatabaseConnection(databaseURL: url, busyTimeoutMilliseconds: 1_000)
            let mode = try connection.writeWithoutTransaction {
                try String.fetchOne($0, sql: "PRAGMA journal_mode = DELETE")
            }
            try connection.close()
            guard mode == "delete" else { throw DBServerError.databaseBusy }
        } catch let error as DatabaseError where error.resultCode == .SQLITE_BUSY {
            throw DBServerError.databaseBusy
        }
    }

    /// Puts a complete file in the place of the closed `live` database. A rename replaces a file in one
    /// step, so at every moment either the old or the new file is there, also if the phone dies.
    static func replace(_ live: URL, with newFile: URL) throws {
        try foldIntoOneFile(newFile)
        // Without this, the rename can survive a power cut and the content not.
        try sync(newFile)
        do {
            try foldIntoOneFile(live)
        } catch let error as DatabaseError where isDamage(error) {
            // The old file cannot be read any more, so its WAL has no use. It must not stay beside the new file.
            for suffix in ["-wal", "-shm", "-journal"] {
                try? FileManager.default.removeItem(atPath: live.path + suffix)
            }
        }
        guard rename(newFile.path, live.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        try? sync(live.deletingLastPathComponent()) // The new file is in place already.
    }

    /// Before 2015 the scores had other names: score or base_score for the supplied number, and user_score
    /// for the learned one. Returns the SQL for both.
    static func relatedScores(_ columns: Set<String>) -> (learned: String, supplied: String) {
        let score = columns.contains("score"), userScore = columns.contains("user_score")
        if columns.contains("basescore") {
            return (score ? "score" : userScore ? "user_score" : "0", "basescore")
        }
        return (userScore ? "user_score" : score ? "score" : "0",
                columns.contains("base_score") ? "base_score" : userScore && score ? "score" : "0")
    }

    /// Copies that the app could not delete, because it was stopped. They can be as big as the database. Only
    /// names that LIME gives. No other process makes these.
    static func deleteOldCopiesOfApp(appGroup: URL, temporary: URL) {
        deleteFiles(in: appGroup) {
            ($0.hasPrefix(".cold.") && $0.contains(".limedb.tmp"))
                || $0.hasPrefix("lime.db.restore_tmp") || $0.hasPrefix("lime.db.default_tmp")
                || $0 == DBServer.sharedPrefsBackupName
        }
        try? FileManager.default.removeItem(at: appGroup.appendingPathComponent(DBServer.preferenceManifestPath))
        deleteFiles(in: temporary) { name in
            ["lime_restore_", "lime_backup_", "lime-import-", "lime-text-import-", "limehd_",
             DBServer.databaseBackupName + "_restore_"].contains { name.hasPrefix($0) }
        }
    }

    /// The same for the keyboard. Two keyboards can run at the same time, so a copy of the last ten minutes may
    /// still be in use.
    static func deleteOldCopiesOfKeyboard(hot: URL, appGroup: URL?, now: Date = Date()) {
        let limit = now.addingTimeInterval(-600)
        deleteFiles(in: hot, before: limit) {
            $0.hasPrefix(".hot-rebuild.") || $0.hasPrefix("lime.db.sync_tmp") || $0.hasPrefix("lime.db.default_tmp")
        }
        guard let appGroup else { return }
        deleteFiles(in: SyncPaths.outboxDir(appGroup), before: limit) {
            $0.hasPrefix(".backup.") && $0.contains(".limedb.tmp")
        }
    }

    private static func deleteFiles(in folder: URL, before limit: Date? = nil, where isOwn: (String) -> Bool) {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where isOwn(name) {
            let url = folder.appendingPathComponent(name)
            if let limit {
                // A copy keeps the modification date of its source. This date is the one of the copy itself.
                guard let changed = try? url.resourceValues(forKeys: [.attributeModificationDateKey])
                        .attributeModificationDate, changed < limit else { continue }
            }
            try? fm.removeItem(at: url)
        }
    }

    static func discard(_ url: URL) {
        for suffix in ["", "-wal", "-shm", "-journal"] {
            try? FileManager.default.removeItem(atPath: url.path + suffix)
        }
    }

    static func checkIntact(_ url: URL) throws {
        let connection = try SyncDatabaseConnection(databaseURL: url)
        try connection.read { try checkIntact($0) }
        try connection.close()
    }

    static func checkIntact(_ db: Database) throws {
        let results = try String.fetchAll(db, sql: "PRAGMA quick_check")
        // LIME builds the search index of the emoji again. It is no data of the user.
        guard !results.isEmpty,
              results.allSatisfy({ $0 == "ok" || $0.contains("inverted index for FTS") }) else {
            throw DBServerError.unusableBackup(results.first ?? "cannot check the database")
        }
    }

    private static func checkVersion(_ db: Database) throws {
        var version = try Int.fetchOne(db, sql: "PRAGMA user_version") ?? 0
        if try hasColumns(["key", "value"], table: "sync_meta", in: db),
           let raw = try String.fetchOne(db, sql: "SELECT value FROM sync_meta WHERE key = 'schema_version'") {
            version = max(version, Int(raw) ?? 0)
        }
        guard version <= currentVersion else { throw DBServerError.backupIsNewer }
    }

    private static func hasColumns(_ columns: [String], table: String, in db: Database) throws -> Bool {
        let found = try String.fetchAll(db, sql: "SELECT lower(name) FROM pragma_table_info(?)", arguments: [table])
        return Set(columns).isSubset(of: found)
    }

    private static func size(_ url: URL) -> Int {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int ?? 0
    }

    private static func sync(_ url: URL) throws {
        let descriptor = open(url.path, O_RDONLY)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(descriptor) }
        guard fcntl(descriptor, F_FULLFSYNC) == 0 || fsync(descriptor) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}

enum SyncDatabaseBootstrap {
    enum Result: Equatable {
        case alreadyPresent
        case adoptedLegacy
        case copiedBundledDefault
    }

    static func ensureKeyboardHotDatabase(hotDatabaseURL: URL,
                                          legacyDatabaseURL: URL?,
                                          bundledDefaultURL: URL) throws -> Result {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: hotDatabaseURL.path) else { return .alreadyPresent }

        if let legacyDatabaseURL,
           fm.fileExists(atPath: legacyDatabaseURL.path),
           quickCheckOK(legacyDatabaseURL) {
            try install(legacyDatabaseURL, at: hotDatabaseURL)
            return .adoptedLegacy
        }

        try install(bundledDefaultURL, at: hotDatabaseURL)
        return .copiedBundledDefault
    }

    /// The keyboard finds either no database or a complete one, never a part of a copy.
    private static func install(_ source: URL, at hotDatabaseURL: URL) throws {
        let copy = URL(fileURLWithPath: hotDatabaseURL.path + ".default_tmp.\(UUID().uuidString)")
        defer { DatabaseFile.discard(copy) }
        try copySQLiteFiles(from: source, to: copy)
        try markBootstrappedHotDatabase(copy)
        try DatabaseFile.replace(hotDatabaseURL, with: copy)
    }

    private static func markBootstrappedHotDatabase(_ databaseURL: URL) throws {
        let meta = try SyncMetaStore(databaseURL: databaseURL)
        _ = try meta.replaceEpochUUID()
        try meta.removeValue(forKey: SyncMetaStore.appliedEpochKey)
        try meta.setAppliedGeneration(try meta.generation())
        // It can come from the app.
        try LearnedRows.startAgain(in: databaseURL)
    }

    private static func quickCheckOK(_ databaseURL: URL) -> Bool {
        do {
            let connection = try SyncDatabaseConnection(databaseURL: databaseURL)
            return try connection.read { db in
                try String.fetchOne(db, sql: "PRAGMA quick_check") == "ok"
            }
        } catch {
            return false
        }
    }

    private static func copySQLiteFiles(from source: URL, to destination: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: destination.deletingLastPathComponent(),
                               withIntermediateDirectories: true)
        for url in sqliteFileSet(for: destination) where fm.fileExists(atPath: url.path) {
            try fm.removeItem(at: url)
        }
        try fm.copyItem(at: source, to: destination)
        for suffix in ["-wal", "-shm"] {
            let sidecar = URL(fileURLWithPath: source.path + suffix)
            guard fm.fileExists(atPath: sidecar.path) else { continue }
            try fm.copyItem(at: sidecar, to: URL(fileURLWithPath: destination.path + suffix))
        }
    }

    private static func sqliteFileSet(for databaseURL: URL) -> [URL] {
        [
            databaseURL,
            URL(fileURLWithPath: databaseURL.path + "-wal"),
            URL(fileURLWithPath: databaseURL.path + "-shm")
        ]
    }
}
