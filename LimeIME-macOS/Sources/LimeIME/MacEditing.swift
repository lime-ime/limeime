import Foundation
import GRDB
import ZIPFoundation

/// The record, phrase, import and export pages of the iPad, for the Mac. Reads take a private copy of lime.db;
/// writes are for a clone that the input method then puts in the place of lime.db (`changeDatabase`).
public enum MacEditing {
    public static let pageSize = 100

    public struct Row: Identifiable, Equatable {
        public let id: String
        public let code: String
        public let word: String
        let record: LimeRecord?
        public static func == (a: Row, b: Row) -> Bool { a.id == b.id && a.code == b.code && a.word == b.word }
    }

    public struct Phrase: Identifiable, Equatable {
        public let id: Int64
        public let first: String
        public let next: String
        let related: Related
        public static func == (a: Phrase, b: Phrase) -> Bool { a.id == b.id && a.first == b.first && a.next == b.next }
    }

    private static func use<T>(_ file: URL, _ work: (LimeDB) throws -> T) throws -> T {
        let database = try LimeDB(path: file.path)
        defer { try? database.closeForReplacement() }
        return try work(database)
    }

    // MARK: Reading. `copy` is a private copy of lime.db.

    public static func records(_ table: String, query: String, byCode: Bool, page: Int, in copy: URL) throws -> (rows: [Row], total: Int) {
        try use(copy) { database in
            let rows = database.getRecordList(table, query.isEmpty ? nil : query, searchByCode: byCode, pageSize, page * pageSize)
                .map { Row(id: $0.id, code: $0.code, word: $0.word, record: $0) }
            var clause = "ifnull(word, '') <> ''"
            var arguments: [String] = []
            if !query.isEmpty {
                clause += byCode ? " AND code LIKE ?" : " AND word LIKE ?"
                arguments = [byCode ? query + "%" : "%" + query + "%"]
            }
            return (rows, database.countRecords(table, clause, arguments.isEmpty ? nil : arguments))
        }
    }

    public static func phrases(query: String, page: Int, in copy: URL) throws -> (rows: [Phrase], total: Int) {
        try use(copy) { database in
            let rows = database.searchRelatedForManagement(query, pageSize, page * pageSize)
                .map { Phrase(id: $0.id, first: $0.parentWord, next: $0.childWord, related: $0) }
            return (rows, database.countRelatedForManagement(query))
        }
    }

    public static func info(_ table: String, _ field: String, in copy: URL) throws -> String {
        try use(copy) { $0.getImConfig(table, field) ?? "" }
    }

    // MARK: Writing. `file` is the clone that takes the place of lime.db.

    private static func mutate(_ mutation: EditorMutation, _ file: URL) throws {
        try use(file) { database in
            let result = try database.performEditorMutation(mutation)
            guard result.affectedRows > 0 else { throw MacTables.Failure.write }
        }
    }

    /// `row` nil: a new word.
    public static func save(_ table: String, _ row: Row?, code: String, word: String, in file: URL) throws {
        if let row {
            try mutate(.updateMapping(table: table, id: row.id, old: row.record, code: code, word: word), file)
        } else {
            try mutate(.addMapping(table: table, code: code, word: word), file)
        }
    }

    public static func delete(_ table: String, _ row: Row, in file: URL) throws {
        try mutate(.deleteMapping(table: table, id: row.id, old: row.record), file)
    }

    public static func save(_ phrase: Phrase?, first: String, next: String, in file: URL) throws {
        if let phrase {
            try mutate(.updateRelated(id: phrase.id, old: phrase.related, parentWord: first, childWord: next), file)
        } else {
            try mutate(.addRelated(parentWord: first, childWord: next), file)
        }
    }

    public static func delete(_ phrase: Phrase, in file: URL) throws {
        try mutate(.deleteRelated(id: phrase.id, old: phrase.related), file)
    }

    public static func clearPhrases(in file: URL) throws {
        try use(file) { _ = try $0.performEditorMutation(.clearTable("related")) }
    }

    public static func setInfo(_ table: String, _ field: String, _ value: String, in file: URL) throws {
        try use(file) { database in
            database.setImConfig(table, field, value)
            guard database.getImConfig(table, field) == value else { throw MacTables.Failure.write }
        }
    }

    // MARK: Import

    /// A file of the user as a table file that `MacTables.install` takes, in a folder of its own. Text files
    /// (.cin, .lime, .txt) go through the parser of the iPhone. The caller removes the folder.
    public static func stage(_ file: URL, table: String) throws -> URL {
        guard ["cin", "lime", "txt"].contains(file.pathExtension.lowercased()) else {
            return try MacTables.prepare(file, table: table)
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LIME-text-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        let text = folder.appendingPathComponent("text.db")
        try use(text) { try $0.importTxtFile(at: file.path, tableName: table, progress: nil) }
        // A new file has an empty table `custom`, which `prepare` would count instead of the imported one.
        let queue = try DatabaseQueue(path: text.path)
        if table != "custom" { try queue.write { try $0.execute(sql: "DROP TABLE IF EXISTS custom") } }
        try queue.close()
        return try MacTables.prepare(text, table: table)
    }

    /// The table of the user takes the place of the present one, as a download does.
    public static func install(_ staged: URL, table: String, preserveLearning: Bool, into live: URL) throws {
        // 自建 has no file to download.
        guard let source = MacTables.sources(table).first ?? (table == "custom" ? MacTables.Source.custom : nil) else { throw MacTables.Failure.file }
        try MacTables.install(staged, source, preserveLearning: preserveLearning, into: live)
    }

    public static func importPhrases(_ file: URL, into live: URL) throws {
        let handle = try FileHandle(forReadingFrom: file)
        let isZip = try handle.read(upToCount: 2) == Data([0x50, 0x4B])
        try handle.close()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LIME-related-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        var source = file
        if isZip {
            let archive = try Archive(url: file, accessMode: .read)
            let path = try DBServer.singleImportDatabase(in: archive.filter { $0.type == .file }.map(\.path))
            guard let entry = archive[path] else { throw MacTables.Failure.file }
            source = folder.appendingPathComponent("related.db")
            _ = try archive.extract(entry, to: source)
        }
        try use(live) { try $0.importDbRelated(source) }
    }

    // MARK: Export. `copy` is a private copy of lime.db.

    /// `.lime` text of a table.
    public static func exportText(_ table: String, from copy: URL, to target: URL) throws {
        try use(copy) { database in
            guard database.exportTxtTable(table, targetFile: target, imConfig: database.getImConfigList(table, nil))
            else { throw MacTables.Failure.write }
        }
    }

    /// `.limedb` of a table, or of the related phrases with "related".
    public static func exportPackage(_ table: String, from copy: URL, to target: URL) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LIME-export-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent(table + ".db")
        let isRelated = table == "related"
        try use(copy) { database in
            guard database.prepareBackup(targetFile: file, tableNames: isRelated ? [] : [table], includeRelated: isRelated)
            else { throw MacTables.Failure.write }
        }
        try? FileManager.default.removeItem(at: target)
        try Archive(url: target, accessMode: .create).addEntry(with: file.lastPathComponent, fileURL: file)
    }
}
