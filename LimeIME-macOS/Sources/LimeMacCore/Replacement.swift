import Foundation
import LimeCoreC
import SQLite3

/// The files of a replacement of lime.db (docs/LIME_MACOS.md, "Change lime.db while the input method runs").
/// No key and no word is logged here.
public enum Replacement {
    public enum Failure: Error, Equatable {
        /// lime-core refused a file.
        case core(Int32, sqlite: Int32)
        /// The new file cannot be typed from.
        case unusable
        /// The new file has the name of lime.db, its folder could not be written to the disk, and the old file could not
        /// take its place again. `previous` still exists.
        case notUndone
    }

    /// The places between two steps of `swap`. A test stops there, as an error or the end of the process would.
    public enum Step: CaseIterable { case settled, marked, kept, renamed }

    /// An open reader of a database, until it is released.
    public final class Reader {
        private var database: OpaquePointer?

        public init(_ file: URL) {
            guard sqlite3_open_v2(file.path, &database, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { return }
            // The first read joins the log. No transaction stays open.
            sqlite3_exec(database, "PRAGMA schema_version", nil, nil, nil)
        }

        deinit { sqlite3_close(database) }
    }

    public static func staged(_ live: URL) -> URL { live.appendingPathExtension("new") }
    public static func previous(_ live: URL) -> URL { live.appendingPathExtension("previous") }

    /// A complete and checked copy of `source` next to `live`. Typing can go on: `live` is only read by name.
    /// `source` stays as it is. It must not be `staged(live)`.
    public static func stage(_ source: URL, live: URL, seed: URL) throws -> URL {
        let manager = FileManager.default
        let file = staged(live)
        remove(file)
        do {
            try manager.copyItem(at: source, to: file)
            // A filled journal or a WAL file is a part of the database.
            for suffix in ["-journal", "-wal"] where manager.fileExists(atPath: source.path + suffix) {
                try manager.copyItem(atPath: source.path + suffix, toPath: file.path + suffix)
            }
            try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            try check(file.path.withUTF8View { lime_learning_settle($0) })
            try check(file.path.withUTF8View { lime_convert_files($0, nil, nil, nil) })
            // A package has no supplied rows of the model, and lime_model_upgrade cannot add them to it (lime_files.h:
            // call lime_model_renew after its restore). A file that has them stays. upgradeModel then judges the file.
            _ = file.path.withUTF8View { copy in seed.path.withUTF8View { lime_model_renew(copy, $0, nil, nil, nil) } }
            // A backup of a phone lacks tables that the Mac types with, as 大易 or the 行列 extensions.
            guard Database.upgradeModel(file, seed: seed), !Database.damaged(file) else { throw Failure.unusable }
            _ = try Model(file: file)
            return file
        } catch {
            remove(file)
            throw error
        }
    }

    /// Put the staged file in the place of `live`. No connection to `live` may be open. An error leaves `live` as it was.
    /// The old file then has the name `previous(live)`, until `finish` or `undo`.
    public static func swap(_ live: URL, step: (Step) throws -> Void = { _ in }) throws {
        let manager = FileManager.default
        let file = staged(live), old = previous(live)
        // A journal of the old file must not stay next to the new one.
        try check(live.path.withUTF8View { lime_learning_settle($0) }, missing: true)
        removeEmptyLog(live)
        try step(.settled)
        try check(file.path.withUTF8View { copy in live.path.withUTF8View { lime_learning_restored(copy, $0) } })
        try check(file.path.withUTF8View { lime_learning_settle($0) })
        try sync(file)
        try step(.marked)
        remove(old)
        if manager.fileExists(atPath: live.path) { try manager.linkItem(at: live, to: old) }
        try step(.kept)
        try rename(file, live)
        do {
            try sync(live.deletingLastPathComponent())
            try step(.renamed)
        } catch {
            do { try undo(live) }
            catch let other {
                NSLog("LIME could not take the previous database back: %@", String(describing: other))
                throw Failure.notUndone
            }
            throw error
        }
    }

    /// The new file is in use.
    public static func finish(_ live: URL) {
        remove(previous(live))
        remove(staged(live))
    }

    /// The old file again, after a `swap` whose result cannot be used.
    public static func undo(_ live: URL) throws {
        guard FileManager.default.fileExists(atPath: previous(live).path) else { return }
        // The log of the file that goes away must not be read with the old one.
        for suffix in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: live.path + suffix) }
        try rename(previous(live), live)
        try sync(live.deletingLastPathComponent())
    }

    /// What a stopped replacement left. The previous file goes only after `live` has opened.
    public static func clean(_ live: URL) {
        remove(staged(live))
        if opens(live) { remove(previous(live)) }
    }

    /// After a stop or a failed `undo`: if `live` does not open and the previous file does, the previous file comes
    /// back. The unusable file gets another name.
    public static func recover(_ live: URL) {
        let old = previous(live)
        guard FileManager.default.fileExists(atPath: old.path), !opens(live), opens(old) else { return }
        do {
            try Database.moveAside(live)
            try rename(old, live)
            try sync(live.deletingLastPathComponent())
        } catch { NSLog("LIME could not take the previous database back: %@", String(describing: error)) }
    }

    /// A sign of the present content of lime.db: it differs after a write. In WAL mode a reader can make an empty log,
    /// which is not a write.
    public static func state(_ live: URL) -> String {
        ["", "-wal"].map { suffix in
            var values = try? FileManager.default.attributesOfItem(atPath: live.path + suffix)
            if suffix == "-wal" && values?[.size] as? Int == 0 { values = nil }
            let time = (values?[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate ?? 0
            return "\(time) \(values?[.size] as? Int ?? 0)"
        }.joined(separator: " ")
    }

    /// A consistent copy of the live file, also while the input method writes into it.
    public static func snapshot(_ live: URL, to file: URL) throws {
        _ = try Database.sql(live, ["VACUUM INTO '" + file.path.replacingOccurrences(of: "'", with: "''") + "'"])
    }

    /// A copy of the live file that shares its blocks where the file system can (clonefile), so that it takes next to no
    /// time and space. Its log is a part of it. The write lock keeps other writers out for the two files.
    public static func clone(_ live: URL, to file: URL) throws {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        guard sqlite3_open_v2(live.path, &database, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK
        else { throw Failure.core(2, sqlite: 0) }
        sqlite3_busy_timeout(database, 2000)
        guard sqlite3_exec(database, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK
        else { throw Failure.core(11, sqlite: 0) }
        defer { sqlite3_exec(database, "ROLLBACK", nil, nil, nil) }
        remove(file)
        for suffix in ["", "-wal"] where FileManager.default.fileExists(atPath: live.path + suffix) {
            guard copyfile(live.path + suffix, file.path + suffix, nil, copyfile_flags_t(COPYFILE_CLONE)) == 0 else {
                let error = errno
                remove(file)
                throw POSIXError(POSIXErrorCode(rawValue: error) ?? .EIO)
            }
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    /// The changes of a staged file go into the file itself and onto the disk.
    public static func settle(_ file: URL) throws {
        try check(file.path.withUTF8View { lime_learning_settle($0) })
        try sync(file)
    }

    public static func discard(_ live: URL) { remove(staged(live)) }

    /// Merge the learning and the tables of `live` into the private file `staged`, through a package of lime-core.
    public static func join(_ live: URL, _ staged: URL) throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let package = folder.appendingPathComponent("live.zip")
        try write(package: package, of: live, settings: nil)
        try merge(package, into: staged)
    }

    /// The backup of lime-core. `settings` is the file lime_prefs.json. The package is not encrypted.
    public static func write(package: URL, of live: URL, settings: URL?) throws {
        try check(live.path.withUTF8View { database in
            (settings?.path ?? "").withUTF8View { preferences in
                package.path.withUTF8View { lime_package_write(database, preferences, $0, nil, nil, nil) }
            }
        })
    }

    /// Merge a package of DIME or of LIME into the private copy `file`. No connection to `file` may be open.
    public static func merge(_ package: URL, into file: URL) throws {
        let temporary = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: temporary) }
        try check(file.path.withUTF8View { database in
            package.path.withUTF8View { source in
                temporary.path.withUTF8View { lime_merge_files(database, source, $0, nil, nil, nil) }
            }
        })
    }

    private static func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LIME-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        return folder
    }

    /// True if LIME can type from the file.
    public static func opens(_ file: URL) -> Bool {
        FileManager.default.fileExists(atPath: file.path) && !Database.damaged(file) && (try? Model(file: file)) != nil
    }

    /// The SQLite of Apple can leave an empty WAL and its index. They must not stay next to another file.
    private static func removeEmptyLog(_ file: URL) {
        let manager = FileManager.default
        let size = (try? manager.attributesOfItem(atPath: file.path + "-wal"))?[.size] as? Int
        guard size == nil || size == 0 else { return }
        for suffix in ["-wal", "-shm"] { try? manager.removeItem(atPath: file.path + suffix) }
    }

    private static func remove(_ file: URL) {
        for suffix in ["", "-journal", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: file.path + suffix) }
    }

    private static func rename(_ file: URL, _ target: URL) throws {
        guard Darwin.rename(file.path, target.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    public static func sync(_ file: URL) throws {
        let descriptor = open(file.path, O_RDONLY)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(descriptor) }
        guard fsync(descriptor) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    private static func check(_ result: LimeResult, missing: Bool = false) throws {
        guard result.code == LIME_OK || (missing && result.code == LIME_NO_DATABASE)
        else { throw Failure.core(numericCast(result.code), sqlite: numericCast(result.sqlite)) }
    }
}
