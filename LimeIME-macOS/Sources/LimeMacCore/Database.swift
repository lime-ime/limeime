import Foundation
import SQLite3
import LimeCoreC

public enum Database {
    public enum Failure: Error { case version, open, query(String), merge }

    /// The writable lime.db of the user. A missing file comes from the seed. A file that
    /// cannot be used gets another name, so that typing goes on. Nothing is deleted. Then the newest safety copy that
    /// passes the check takes its place, else the seed.
    /// - Parameter extract: takes lime.db out of a safety copy into a folder. Without it, no copy is used.
    /// - Parameter recovered: a damaged file was replaced, by this copy or by the seed (nil).
    public static func prepare(seed: URL, directory: URL, extract: ((URL, URL) throws -> URL)? = nil,
                               recovered: (URL?) -> Void = { _ in }) throws -> URL {
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        let file = directory.appendingPathComponent("lime.db")
        // A replacement that did not end can have left the complete old file.
        Replacement.recover(file)
        var folder: ObjCBool = false
        if manager.fileExists(atPath: file.path, isDirectory: &folder) {
            if !folder.boolValue { try? manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path) }
            if damaged(file) {
                // The copy is ready before the damaged file goes, so that a stop in between does not lose it.
                let used = extract.flatMap { stageSafetyCopy(of: file, seed: seed, extract: $0) }
                try moveAside(file)
                if used != nil, Darwin.rename(Replacement.staged(file).path, file.path) != 0 {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
                recovered(used)
            }
        }
        if !manager.fileExists(atPath: file.path) {
            // A journal without its database must not be applied to the new one.
            try moveAside(file)
            let temporary = directory.appendingPathComponent(UUID().uuidString)
            defer { try? manager.removeItem(at: temporary) }
            try manager.copyItem(at: seed, to: temporary)
            try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temporary.path)
            if renamex_np(temporary.path, file.path, UInt32(RENAME_EXCL)) != 0 {
                let error = errno
                if error != EEXIST { throw POSIXError(POSIXErrorCode(rawValue: error) ?? .EIO) }
            }
        }
        return file
    }

    /// The newest good safety copy, ready at `Replacement.staged(live)`.
    private static func stageSafetyCopy(of live: URL, seed: URL, extract: (URL, URL) throws -> URL) -> URL? {
        let manager = FileManager.default
        for copy in SafetyBackup.list(of: live).reversed() {
            let folder = manager.temporaryDirectory.appendingPathComponent("LIME-" + UUID().uuidString)
            defer { try? manager.removeItem(at: folder) }
            do {
                try manager.createDirectory(at: folder, withIntermediateDirectories: true,
                                            attributes: [.posixPermissions: 0o700])
                _ = try Replacement.stage(try extract(copy, folder), live: live, seed: seed)
                return copy
            } catch { NSLog("LIME cannot use a safety backup: %@", String(describing: error)) }
        }
        return nil
    }

    /// Run SQL on a file. The result is the first value of the last statement.
    @discardableResult
    static func sql(_ file: URL, _ statements: [String]) throws -> String? {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        guard sqlite3_open_v2(file.path, &database, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { throw Failure.open }
        sqlite3_busy_timeout(database, 2000)
        var value: String?
        for text in statements {
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            guard sqlite3_prepare_v2(database, text, -1, &statement, nil) == SQLITE_OK else { throw Failure.query(String(cString: sqlite3_errmsg(database))) }
            var code = sqlite3_step(statement)
            value = code == SQLITE_ROW ? sqlite3_column_text(statement, 0).map { String(cString: $0) } : nil
            while code == SQLITE_ROW { code = sqlite3_step(statement) }
            guard code == SQLITE_DONE else { throw Failure.query(String(cString: sqlite3_errmsg(database))) }
        }
        return value
    }

    /// Bring the model of an existing database to the model of the seed through lime-core. Learning stays.
    /// It can take some seconds, so call it on a worker. False: lime-core could not do it now.
    @discardableResult
    public static func upgradeModel(_ file: URL, seed: URL) -> Bool {
        file.path.withText { database in seed.path.withText { lime_model_upgrade(database, $0) != 0 } }
    }

    /// The journal mode of the live file on the Mac. A reader then never waits for a writer, and lime-core reads without
    /// a wait (lime_ld.h: DELETE and WAL are both correct, and lime-core does not change the mode). It needs a moment
    /// without another connection; a busy file keeps its mode until the next start.
    public static func useWAL(_ file: URL) {
        _ = try? sql(file, ["PRAGMA journal_mode=WAL"])
    }

    /// True only if the file cannot be used. A busy database is not damaged.
    public static func damaged(_ file: URL) -> Bool {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        var code = sqlite3_open_v2(file.path, &database, SQLITE_OPEN_READWRITE, nil)
        if code == SQLITE_OK {
            if sqlite3_db_readonly(database, "main") == 1 { return true }
            sqlite3_busy_timeout(database, 2000)
            for sql in ["PRAGMA quick_check(1)", "SELECT userscore FROM ngram LIMIT 1", "SELECT code FROM phonetic LIMIT 1",
                        "SELECT code FROM array LIMIT 1", "SELECT code FROM cj LIMIT 1"] {
                var statement: OpaquePointer?
                defer { sqlite3_finalize(statement) }
                code = sqlite3_prepare_v2(database, sql, -1, &statement, nil)
                if code == SQLITE_OK { code = sqlite3_step(statement) }
                if code == SQLITE_ROW, sql.hasPrefix("PRAGMA"),
                   sqlite3_column_text(statement, 0).map({ String(cString: $0) }) != "ok" { return true }
                if code == SQLITE_ROW || code == SQLITE_DONE { code = SQLITE_OK }
                if code != SQLITE_OK { break }
            }
        }
        return ![SQLITE_OK, SQLITE_BUSY, SQLITE_LOCKED, SQLITE_FULL, SQLITE_NOMEM, SQLITE_INTERRUPT].contains(code & 0xff)
    }

    static func moveAside(_ file: URL) throws {
        let manager = FileManager.default
        let stamp = "\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(8))"
        for suffix in ["", "-journal", "-wal", "-shm"] where manager.fileExists(atPath: file.path + suffix) {
            try manager.moveItem(atPath: file.path + suffix, toPath: file.path + ".damaged-" + stamp + suffix)
            NSLog("LIME moved a damaged database file aside")
        }
    }

    static func checkVersion() throws {
        guard lime_core_version() == LIME_CORE_VERSION, lime_sqlite_version(nil).code == LIME_OK
        else { throw Failure.version }
    }

}

extension String {
    func withUTF8View<T>(_ body: (LimeUtf8) -> T) -> T {
        withCString { body(LimeUtf8(data: $0, size: utf8.count)) }
    }

    func withText<T>(_ body: (LimeDeskText) -> T) -> T {
        Array(utf16).withUnsafeBufferPointer { body(LimeDeskText(data: $0.baseAddress, size: $0.count)) }
    }
}

extension LimeDeskText {
    var string: String { String(decoding: UnsafeBufferPointer(start: data, count: size), as: UTF16.self) }
}

/// Call each model on one thread. Visitors must copy the borrowed strings before returning.
public final class Model {
    let handle: OpaquePointer

    let file: URL
    /// A query failed. The host then checks the database again.
    public private(set) var failed = false
    /// The two-key codes of `dayi` in memory, and the generation of the rows.
    private var twoKeyTable: (generation: Int32, table: OpaquePointer)?

    public init(file: URL) throws {
        self.file = file
        try Database.checkVersion()
        guard let opened = file.path.withText({ lime_model_open($0, LimeDeskText(), 0, 0) })
        else { throw Database.Failure.open }
        handle = opened
    }

    deinit {
        lime_dayi2_table_free(twoKeyTable?.table)
        lime_model_close(handle)
    }

    /// The methods that have a table. 行列 can also type with 行列40 alone.
    public var availableInputMethods: [InputMethod] {
        func hasRows(_ table: String) -> Bool {
            table.withText { name in
                var source = LimeDeskTableSource(name: name, order: Int32(LimeDeskTableOrderTable), supplied: 0)
                return lime_model_table_rows(handle, &source, 1, Int32(LimeDeskTableSearchExact),
                                             LimeDeskText(), nil, nil) == LimeDeskTableStateComplete
            }
        }
        return InputMethod.allCases.filter { hasRows($0.rawValue) || $0 == .array && hasRows("array40") }
    }

    /// The methods that the user switched off, on the 輸入法 page or on a phone.
    public var offInputMethods: Set<InputMethod> {
        Set(InputMethod.allCases.filter { info($0.rawValue, "disable") == "true" })
    }

    func info(_ table: String, _ key: String) -> String? {
        var value: String?
        let result = table.withText { source in
            key.withText { name in
                withUnsafeMutablePointer(to: &value) { output in
                    lime_model_table_info(handle, source, name, { context, text in
                        context!.assumingMemoryBound(to: String?.self).pointee = text.string
                    }, output)
                }
            }
        }
        return result == 1 ? value : nil
    }

    /// The characters of the first codes of a table, as LIME looks for digits and symbols (detectIMCapabilities).
    func codeCharacters(_ table: String) -> Set<Character> {
        var database: OpaquePointer?
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement); sqlite3_close(database) }
        guard InputMethod(rawValue: table) != nil,
              sqlite3_open_v2(file.path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              sqlite3_prepare_v2(database, "SELECT code FROM \(table) LIMIT 2000", -1, &statement, nil) == SQLITE_OK
        else { return [] }
        var result: Set<Character> = []
        while sqlite3_step(statement) == SQLITE_ROW {
            if let text = sqlite3_column_text(statement, 0) {
                result.formUnion(String(cString: text).lowercased().filter { $0.isASCII && !$0.isWhitespace })
            }
        }
        return result
    }

    private func collect(codes: Bool, _ call: (LimeDeskTableVisit, UnsafeMutableRawPointer) -> Int32) -> [String] {
        var result: [String] = []
        let word: LimeDeskTableVisit = { context, row in
            context!.assumingMemoryBound(to: [String].self).pointee.append(row!.pointee.word.string)
            return 1
        }
        let code: LimeDeskTableVisit = { context, row in
            context!.assumingMemoryBound(to: [String].self).pointee.append(row!.pointee.code.string)
            return 1
        }
        // lime-core reads without a wait for a lock. A commit, as of an added table, holds one for a moment.
        var status = withUnsafeMutablePointer(to: &result) { call(codes ? code : word, $0) }
        var attempts = 0
        while status == Int32(LimeDeskTableStateFailed), attempts < 100 {
            usleep(3000)
            attempts += 1
            result = []
            status = withUnsafeMutablePointer(to: &result) { call(codes ? code : word, $0) }
        }
        if status == Int32(LimeDeskTableStateFailed) { failed = true }
        return status == LimeDeskTableStateComplete ? result : []
    }

    /// `codes`: the codes of the rows instead of their words, in the same order.
    func words(_ table: String, _ code: String, reverse: Bool = false, codes: Bool = false) -> [String] {
        let search = reverse ? LimeDeskTableSearchWord :
            (code.contains("*") || code.contains("?") ? LimeDeskTableSearchPattern : LimeDeskTableSearchExact)
        return table.withText { name in
            var source = LimeDeskTableSource(name: name, order: Int32(LimeDeskTableOrderTable), supplied: 0)
            return code.withText { text in
                collect(codes: reverse || codes) { lime_model_table_rows(handle, &source, 1, Int32(search), text, $0, $1) }
            }
        }
    }

    /// The rule of the column `code3r`, as DIME 2 asks for it (CTableDictionaryEngine::DayiRule).
    static let dayiRule: UInt32 = 2

    /// The characters of a two-key code, each one time. As DIME 2 (DayiTwoCode.cpp, FindRows): from the column `code3r`,
    /// and if the table has no such column of this rule, from the rows in memory. lime-core has both, and writes nothing.
    func dayiTwoCode(_ code: String) -> [String] {
        var result: [String] = []
        let add: @convention(c) (UnsafeMutableRawPointer?, LimeDeskText) -> Void = { context, word in
            context!.assumingMemoryBound(to: [String].self).pointee.append(word.string)
        }
        code.withText { text in
            withUnsafeMutablePointer(to: &result) { output -> Void in
                if lime_model_dayi2_rows(handle, Self.dayiRule, text, add, output) == 1 { return }
                guard let table = memoryTwoKeyTable() else { return }
                lime_dayi2_table_rows(table, text, add, output)
            }
        }
        return result
    }

    /// The code and the word of each row, one after the other.
    private struct TableRows {
        var units: [UInt16] = []
        var sizes: [(Int, Int)] = []
    }

    private func readDayi(into rows: inout TableRows) -> Int32 {
        let add: LimeDeskTableVisit = { context, row in
            let rows = context!.assumingMemoryBound(to: TableRows.self)
            let code = row!.pointee.code, word = row!.pointee.word
            rows.pointee.units.append(contentsOf: UnsafeBufferPointer(start: code.data, count: code.size))
            rows.pointee.units.append(contentsOf: UnsafeBufferPointer(start: word.data, count: word.size))
            rows.pointee.sizes.append((code.size, word.size))
            return 1
        }
        let all: [UInt16] = Array("*".utf16)
        let name: [UInt16] = Array(InputMethod.dayi.rawValue.utf16)
        return name.withUnsafeBufferPointer { name -> Int32 in
            all.withUnsafeBufferPointer { all -> Int32 in
                var source = LimeDeskTableSource(name: LimeDeskText(data: name.baseAddress, size: name.count),
                                                 order: Int32(LimeDeskTableOrderTable), supplied: 0)
                let pattern = LimeDeskText(data: all.baseAddress, size: all.count)
                return withUnsafeMutablePointer(to: &rows) { output in
                    lime_model_table_rows(handle, &source, 1, Int32(LimeDeskTableSearchPattern), pattern, add, output)
                }
            }
        }
    }

    /// The rows are in the order of the table, as the list of the full codes has them.
    private func memoryTwoKeyTable() -> OpaquePointer? {
        let generation = lime_model_generation(handle)
        if let twoKeyTable, twoKeyTable.generation == generation { return twoKeyTable.table }
        var rows = TableRows()
        var status = Int32(LimeDeskTableStateFailed)
        var attempts = 0
        while status == Int32(LimeDeskTableStateFailed), attempts < 100 {
            if attempts > 0 { usleep(3000) }
            attempts += 1
            rows = TableRows()
            status = readDayi(into: &rows)
        }
        if status == Int32(LimeDeskTableStateFailed) { failed = true }
        guard status == Int32(LimeDeskTableStateComplete) else { return nil }
        let table = rows.units.withUnsafeBufferPointer { storage -> OpaquePointer? in
            var offset = 0
            let pairs = rows.sizes.map { code, word -> LimeDeskPair in
                defer { offset += code + word }
                return LimeDeskPair(context: LimeDeskText(data: storage.baseAddress! + offset, size: code),
                                    word: LimeDeskText(data: storage.baseAddress! + offset + code, size: word))
            }
            return lime_dayi2_table(pairs, pairs.count)
        }
        guard let table else { return nil }
        lime_dayi2_table_free(twoKeyTable?.table)
        twoKeyTable = (lime_model_generation(handle), table)
        return table
    }

    func array(_ code: String, mode: Int = LimeDeskArrayConvert, extensions: Int = 0, codes: Bool = false) -> [String] {
        code.withText { text in
            collect(codes: codes || mode == LimeDeskArrayWord || mode == LimeDeskArraySpecialWord) {
                lime_model_array_rows(handle, Int32(mode), Int32(extensions), text, $0, $1)
            }
        }
    }
}

/// Its own connection to the same database. Requests run on a serial background
/// queue and carry the document revision. These are the next words that
/// lime_model_next_typed and lime_model_next_picked learn.
public final class NextWords {
    public struct Word: Equatable {
        public let text: String
        let before: Int32
        let kind: Int32
    }

    private let model: Model
    /// One queue for all, so that `drain` can wait for every request.
    private static let queue = DispatchQueue(label: "org.limeime.LIME.next", qos: .userInitiated)

    /// Wait until no request reads the database.
    public static func drain() { queue.sync {} }

    public init(file: URL) throws { model = try Model(file: file) }

    func words(_ text: String, last: Int, limit: Int = 100) -> [Word] {
        Self.words(model, text, last: last, limit: limit)
    }

    /// The next words through a connection of the caller, on the thread that owns it.
    static func words(_ model: Model, _ text: String, last: Int, limit: Int) -> [Word] {
        var result: [Word] = []
        let status = text.withText { before in
            withUnsafeMutablePointer(to: &result) { output in
                lime_model_next(model.handle, before, Int32(last), nil, 0, Int32(limit), { context, words, count in
                    context!.assumingMemoryBound(to: [Word].self).pointee =
                        UnsafeBufferPointer(start: words, count: count).map {
                            Word(text: $0.text.string, before: numericCast($0.before), kind: numericCast($0.kind))
                        }
                }, output)
            }
        }
        return status == 1 ? result : []
    }

    public func request(_ text: String, last: Int, completion: @escaping ([Word]) -> Void) {
        Self.queue.async { [self] in
            let result = words(text, last: last)
            DispatchQueue.main.async { completion(result) }
        }
    }
}
