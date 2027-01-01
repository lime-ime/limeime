import Foundation
import GRDB
import ZIPFoundation

/// The tables of the 輸入法 page of the Mac: the supplied list of the iPad (`IMCatalog`), and their download, removal and switch.
/// The writes use the code of the iPhone. The input method runs them on a clone of lime.db (`changeDatabase`).
public enum MacTables {
    public struct Source: Identifiable, Equatable {
        let variant: IMVariant
        public var id: String { variant.id }
        public var name: String { variant.name }
        public var table: String { variant.tableName }
        public var records: Int { variant.recordCount }
        public var size: String { variant.sizeString }
        public var version: String? { variant.version }
        /// 自建, as `seedCustomIM` of the iPad registers it.
        static let custom = Source(variant: IMVariant(id: "custom", name: "自建", filename: "", tableName: "custom",
                                                      imName: "custom", label: "自建", keyboardId: "limenum",
                                                      recordCount: 0, compressedKB: 0))
    }

    public struct Installed: Equatable {
        public let rows: Int
        public let version: String
        public let isOn: Bool
        public let hasUpdate: Bool
        /// Phrases of an older supplied table. The new one of 注音 has none.
        public let hasPhrases: Bool
    }

    public enum Failure: LocalizedError {
        case download(Int), file, write

        public var errorDescription: String? {
            switch self {
            case .download(let status): return "下載失敗（\(status)）"
            case .file: return "下載的檔案不是可用的字根表。原有資料沒有變更。"
            case .write: return "無法寫入資料庫"
            }
        }
    }

    /// The methods and tables of the iPad, in its order. Each name is also its table.
    public static var tables: [String] { IMCatalog.families.map(\.id) }

    /// A folder instead of the table branch, for a test. A debug build also takes `LIME_TABLE_FOLDER`.
    public static var folder: URL?

    public static func sources(_ table: String) -> [Source] {
        IMCatalog.families.first { $0.id == table }?.variants.map(Source.init) ?? []
    }

    static func address(_ source: Source) -> URL {
        folder?.appendingPathComponent(source.variant.filename) ?? source.variant.downloadURL
    }

    private static func read<T>(_ file: URL, _ work: (Database) throws -> T) throws -> T {
        var configuration = Configuration()
        configuration.readonly = true
        configuration.busyMode = .timeout(1)
        let queue = try DatabaseQueue(path: file.path, configuration: configuration)
        defer { try? queue.close() }
        return try queue.read(work)
    }

    private static func value(_ db: Database, _ table: String, _ title: String) throws -> String {
        try String.fetchOne(db, sql: "SELECT desc FROM im WHERE code = ? AND title = ? LIMIT 1", arguments: [table, title]) ?? ""
    }

    /// The table in lime.db, or nil if it has no rows. `supplied` is the lime.db of the installation.
    public static func installed(_ table: String, in live: URL, supplied: URL?) throws -> Installed? {
        let present = try supplied.map { try read($0) { try value($0, table, "version") } } ?? ""
        return try read(live) { db in
            guard try db.tableExists(table) else { return nil }
            let rows = try Int.fetchOne(db, sql: "SELECT count(*) FROM \(table)") ?? 0
            guard rows > 0 else { return nil }
            let version = try value(db, table, "version")
            // A table of an earlier installation can have the version of the supplied file.
            let source = try value(db, table, "source")
            let older = version != present && IMOlderTable.isOlder(table, source: source, version: version)
            var phrases = false
            if table == "phonetic" && older {
                phrases = try Int.fetchOne(db, sql: "SELECT count(*) FROM (SELECT 1 FROM phonetic WHERE length(word) > 1 LIMIT 10001)") ?? 0 > 10_000
            }
            return Installed(rows: rows, version: version, isOn: try value(db, table, "disable") != "true",
                             hasUpdate: older, hasPhrases: phrases)
        }
    }

    /// Download the file and make it ready for `install`. The present table does not change. `completion` runs on a worker,
    /// with a file in a folder of its own that the caller removes.
    @discardableResult
    public static func download(_ source: Source,
                                completion: @escaping (Result<URL, Error>) -> Void) -> URLSessionDownloadTask {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 300
        let session = URLSession(configuration: configuration)
        let task = session.downloadTask(with: address(source)) { file, response, error in
            completion(Result {
                if let error { throw error }
                if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 { throw Failure.download(status) }
                guard let file else { throw Failure.file }
                return try prepare(file, table: source.table)
            })
        }
        task.resume()
        session.finishTasksAndInvalidate()
        return task
    }

    /// A checked copy of a table file, with the key settings of the Mac.
    static func prepare(_ file: URL, table: String) throws -> URL {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent("LIME-table-" + UUID().uuidString)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        do {
            let staged = folder.appendingPathComponent("table.db")
            let handle = try FileHandle(forReadingFrom: file)
            let isZip = try handle.read(upToCount: 2) == Data([0x50, 0x4B])
            try handle.close()
            if isZip {
                let archive = try Archive(url: file, accessMode: .read)
                let path = try DBServer.singleImportDatabase(in: archive.filter { $0.type == .file }.map(\.path))
                guard let entry = archive[path] else { throw Failure.file }
                _ = try archive.extract(entry, to: staged)
            } else {
                try manager.copyItem(at: file, to: staged)
            }
            try addKeys(to: staged, table: table)
            return staged
        } catch {
            try? manager.removeItem(at: folder)
            throw error is Failure ? error : Failure.file
        }
    }

    /// The keys that the Mac types with, where the file for the phones differs.
    private static let macKeys: [String: [(String, String)]] = [
        "phonetic": [
            ("endkey", #"3467"#),
            ("imkeynames", #"ㄝ|ㄦ|ㄡ|ㄥ|ㄢ|ㄅ|ㄉ|ˇ|ˋ|ㄓ|ˊ|˙|ㄚ|ㄞ|ㄤ|ㄇ|ㄖ|ㄏ|ㄎ|ㄍ|ㄑ|ㄕ|ㄘ|ㄛ|ㄨ|ㄜ|ㄠ|ㄩ|ㄙ|ㄟ|ㄣ|ㄆ|ㄐ|ㄋ|ㄔ|ㄧ|ㄒ|ㄊ|ㄌ|ㄗ|ㄈ"#),
            ("imkeys", #",-./0123456789;abcdefghijklmnopqrstuvwxyz"#),
            ("selkey", #"123456789"#)
        ],
        "array": [
            ("imkeynames", #"1-|5v|3v|3-|3^|4-|5-|6-|8^|7-|8-|9-|7v|6v|9^|0^|1^|4^|2-|5^|7^|4v|2^|2v|6^|1v|9v|0v|0-|8v|?|*"#),
            ("imkeys", #"abcdefghijklmnopqrstuvwxyz./;,?*"#),
            ("selkey", #"1234567890"#)
        ]
    ]

    /// The files on the table branch are made for the phones: without the keys of the Mac, 行列 would have other names of
    /// its keys, and 注音 would get other code keys and end keys.
    private static func addKeys(to staged: URL, table: String) throws {
        let keys = macKeys[table] ?? []
        let queue = try DatabaseQueue(path: staged.path)
        defer { try? queue.close() }
        try queue.write { db in
            guard try String.fetchOne(db, sql: "PRAGMA quick_check(1)") == "ok" else { throw Failure.file }
            // As the import of the iPhone, a table `custom` counts first.
            let rows = try db.tableExists("custom") ? "custom" : table
            guard try db.tableExists(rows), try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM \(rows))") == true else { throw Failure.file }
            guard !keys.isEmpty, try db.tableExists("im") else { return }
            try db.execute(sql: "DELETE FROM im WHERE code = ? AND title IN ('imkeys', 'imkeynames', 'selkey', 'endkey')",
                           arguments: [table])
            for (title, value) in keys {
                try db.execute(sql: "INSERT INTO im (code, title, desc) VALUES (?, ?, ?)", arguments: [table, title, value])
            }
        }
    }

    private static func write(_ live: URL, _ work: (LimeDB) throws -> Void) throws {
        let database = try LimeDB(path: live.path)
        defer { try? database.closeForReplacement() }
        try work(database)
    }

    /// True if the new table comes over rows that the user may have changed and that the import cannot tell from the
    /// supplied ones: the page then asks. The import knows them from the `old_rows` of the file.
    public static func replacementNeedsQuestion(_ prepared: URL, present: Installed?) -> Bool {
        guard present != nil else { return false }
        return (try? read(prepared) { try $0.tableExists("old_rows") }) != true
    }

    /// The one table and its rows in `im` change. 行列 also gets 簡碼, 特別碼 and 詞庫, and 注音 its symbol list, from the file
    /// (`SuppliedInputTables`, which keeps rows of the user). The other tables stay.
    public static func install(_ prepared: URL, _ source: Source, preserveLearning: Bool, into live: URL) throws {
        try write(live) { database in
            let table = source.table
            let wasOff = database.getImConfig(table, "disable") == "true"
            try database.performTableLifecycleMutation(.replaceFromStaging(table: table, stagingDatabaseURL: prepared,
                sourceTable: nil, preserveLearning: preserveLearning, publishImmediately: false), phoneticType: "",
                keepsRowsOfUser: true)
            try database.registerIM(imName: source.variant.imName, tableName: table,
                                    label: source.variant.label, keyboardId: source.variant.keyboardId)
            // 自建 also gets a keyboard for the phones, as the iPad gives it after an import.
            if table == "custom" { try database.seedCustomIM() }
            if wasOff { database.updateIMEnabled(imName: table, enabled: false) }
        }
        try SuppliedInputTables.copy(from: prepared, table: source.table, into: live.path)
    }

    public static func remove(_ table: String, preserveLearning: Bool, from live: URL) throws {
        try write(live) {
            try $0.performTableLifecycleMutation(.delete(table: table, preserveLearning: preserveLearning,
                                                         publishImmediately: false), phoneticType: "",
                                                 keepsRowsOfUser: true)
        }
    }

    public static func setOn(_ table: String, _ on: Bool, in live: URL) throws {
        try write(live) { database in
            database.updateIMEnabled(imName: table, enabled: on)
            guard database.getImConfig(table, "disable") == (on ? "false" : "true") else { throw Failure.write }
        }
    }
}
