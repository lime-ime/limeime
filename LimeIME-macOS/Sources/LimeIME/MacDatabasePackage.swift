import Foundation
import GRDB
import ZIPFoundation

/// A backup file that the 資料庫 page of the Mac reads: a package of lime-core (lime_package_write of LIME, or a backup
/// of DIME), or a backup of a phone, which has no manifest.
public enum MacDatabasePackage {
    public enum Kind: Equatable {
        /// A backup of LIME takes the place of lime.db.
        case replace
        /// A backup of DIME joins it, with lime_merge_files.
        case merge
    }

    /// What the file is. It throws the text for the user if the file cannot be restored.
    public static func kind(of url: URL) throws -> Kind {
        try DBServer.checkRestoreArchive(url)
        let archive = try Archive(url: url, accessMode: .read)
        guard let entry = entry("manifest.json", in: archive) else {
            _ = try database(in: archive)
            return .replace
        }
        guard entry.uncompressedSize <= 1 << 20,
              let root = try? JSONSerialization.jsonObject(with: read(entry, of: archive)) as? [String: Any],
              root["kind"] as? String == "full-backup" else { throw DBServerError.invalidRestoreArchive(url.path) }
        if let format = root["format"] as? Int, format > 2 { throw DBServerError.backupIsNewer }
        guard root["product"] as? String == "LIME" else { return .merge }
        // A test version of LIME 7 kept the learning in a second file. A restore of lime.db alone would lose it.
        let files = root["files"] as? [[String: Any]] ?? []
        if files.contains(where: { $0["role"] as? String == "learning" }) {
            throw DBServerError.invalidRestoreSource("這是 LIME 7 測試版的備份，無法還原。原有資料沒有變更。")
        }
        _ = try database(in: archive)
        return .replace
    }

    /// preferences/lime_prefs.json of the file, or nil.
    public static func settings(in url: URL) throws -> Data? {
        let archive = try Archive(url: url, accessMode: .read)
        let found = archive.first {
            $0.type == .file && ("/" + DBServer.backupEntryName($0.path)).hasSuffix("/" + DBServer.preferenceManifestPath)
        }
        guard let found, found.uncompressedSize <= 1 << 20 else { return nil }
        return try read(found, of: archive)
    }

    /// lime.db of a `.replace` file in `folder`, checked as the iPad checks a backup, and brought to the present form.
    public static func extract(from url: URL, into folder: URL) throws -> URL {
        let archive = try Archive(url: url, accessMode: .read)
        let backup = try database(in: archive)
        let file = folder.appendingPathComponent("lime.db")
        try archive.extractChecked(backup, to: file)
        // SQLite finds the journal of an old backup only under this name.
        let name = DBServer.backupEntryName(backup.path) + "-journal"
        if let journal = archive.first(where: { DBServer.backupEntryName($0.path) == name }) {
            try archive.extractChecked(journal, to: URL(fileURLWithPath: file.path + "-journal"))
        }
        try DatabaseFile.checkBackup(file)
        do {
            // The migration of an old version of LIME, and the indexes that its tables did not have.
            let database = try LimeDB(path: file.path)
            database.checkAndUpdateRelatedTable()
            database.createMissingCodeIndexes()
            try database.closeForReplacement()
        } catch let error as DatabaseError {
            throw DatabaseFile.backupError(error)
        }
        return file
    }

    /// The row of the 注音 keyboard of the phones fits `type`, which the backup of the Mac says. `file` is a copy of
    /// lime.db. A keyboard that is not one of 注音 stays.
    public static func fitPhoneLayout(of file: URL, to type: String) throws {
        let queue = try DatabaseQueue(path: file.path)
        try queue.write { database in
            try database.execute(sql: """
                UPDATE im SET keyboard = 'phonetic' WHERE code = 'phonetic' AND title = 'keyboard'
                AND keyboard IN ('phoneticet41', 'limenum', 'et26', 'hsu') AND keyboard <> ?
                """, arguments: [LimeDB.phoneticLayout(ofType: type)])
        }
        try queue.close()
        let database = try LimeDB(path: file.path)
        try database.fitRestoredPhoneticLayout(to: type)
        try database.closeForReplacement()
    }

    /// The text for a result code of lime-core (lime_files.h).
    public static func refusal(_ code: Int32) -> Error {
        switch code {
        case 2: return DBServerError.missingDatabaseInRestoreArchive
        case 3, 4: return DBServerError.writeFailed
        case 7: return DBServerError.backupIsNewer
        case 11: return DBServerError.databaseBusy
        default: return DBServerError.unusableBackup(String(code))
        }
    }

    /// An error of the chosen file in the texts of the iPad, which are all in Chinese.
    public static func text(of error: Error) -> Error {
        if error is DBServerError { return error }
        let known = DBServerError.forUser(error)
        return known is DBServerError ? known : DBServerError.unusableBackup("")
    }

    /// The text for a change that did not start.
    public static func notStarted(busy: Bool) -> Error {
        busy ? DBServerError.databaseBusy : DBServerError.datasourceUnavailable
    }

    private static func entry(_ name: String, in archive: Archive) -> Entry? {
        archive.first { $0.type == .file && DBServer.backupEntryName($0.path) == name }
    }

    /// The one lime.db: "lime.db" on a phone of Apple, "databases/lime.db" in a package and on Android.
    private static func database(in archive: Archive) throws -> Entry {
        let found = archive.filter {
            $0.type == .file && (DBServer.backupEntryName($0.path) as NSString).lastPathComponent == DBServer.databaseName
        }
        guard found.count < 2 else { throw DBServerError.severalDatabasesInRestoreArchive }
        guard let database = found.first else { throw DBServerError.missingDatabaseInRestoreArchive }
        return database
    }

    private static func read(_ entry: Entry, of archive: Archive) throws -> Data {
        var data = Data()
        let checksum = try archive.extract(entry) { data.append($0) }
        guard checksum == entry.checksum else { throw DBServerError.damagedArchive }
        return data
    }
}
