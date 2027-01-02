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
import CoreFoundation
import GRDB
import LimeCoreC
import ZIPFoundation

// SQL operations layer — full port of LimeDB.java (~5700 lines) to Swift/GRDB.
// All parameterized queries against lime.db.
// Port target: LimeDB.java + LimeSQLiteOpenHelper.java

// MARK: - Supporting Types

/// Raw im-table row (key-value config entry for an IM).
/// Mirrors Android's ImConfig.java data class as returned by getImConfigList().
struct LimeImConfigRow {
    var id: Int = 0
    var code: String = ""
    var title: String = ""
    var desc: String = ""
    var keyboard: String = ""
    var disable: Bool = false
    var selkey: String = ""
    var endkey: String = ""
    var spacestyle: String = ""

    func getTitle() -> String { title }
    func getDesc() -> String { desc }
}

// MARK: - LimeDB

/// A value that the keyboard, the candidate search, the cache and the learning use at the same time. Without a lock, two
/// threads that change a dictionary at once can crash the keyboard. The lock is held only while the value itself is read or
/// changed, so no other lock and no query can come in between.
@propertyWrapper
final class Locked<Value> {
    private let lock = NSLock()
    private var value: Value

    init(wrappedValue: Value) { value = wrappedValue }

    var wrappedValue: Value {
        get {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
        _modify {
            lock.lock()
            defer { lock.unlock() }
            yield &value
        }
    }
}

final class LimeDB {

    // MARK: - GRDB connection
    private let dbQueue: ReplaceableDatabaseQueue
    private let ldSearch: LdSearch
    private let databasePath: String
    private let tracksHotLearning: Bool

    // MARK: - State (mirroring Android's instance fields)
    @Locked private var currentTableName: String = "custom"
    private static var _databaseOnHold: Bool = false
    private var _finishFlag: Bool = false
    private var _countImported: Int = 0
    private var _progressPercentageDone: Int = 0

    // Key mapping caches (mirrors Android's keysDefMap, keysReMap)
    @Locked private var keysDefMap: [String: [String: String]] = [:]

    /// The keys of the last search, and the reading of its first result in standard keys. Only for 許氏 and 倚天 26 keys.
    @Locked private var lastCode: String = ""
    @Locked private var lastReading: String?

    // MARK: - Preference-driven behaviour knobs (mirrors Android LIMEPref fields read by LimeDB)

    /// Cap on similar-code (partial-match) candidates per query (mirrors getSimilarCodeCandidates()).
    /// Default 20 matches Android's SharedPreferences default ("similiar_list", "20").
    var similarCodeCandidatesCap: Int = 20

    /// When false, `addOrUpdateRelatedPhraseRecord` is a no-op (mirrors getLearnRelatedWord()).
    var learnRelatedWords: Bool = true

    /// When true, sort results by score DESC, basescore DESC (mirrors getSortSuggestions()).
    /// iOS is always soft-keyboard so this mirrors the softKeyboard=true path in Android.
    var sortSuggestions: Bool = true

    // MARK: - Phonetic Keyboard Type (spec §5 preProcessingRemappingCode)
    // Remap cache: key = tableName + "|" + phoneticKeyboardType, value = char→char map
    @Locked private var remapCacheInitial: [String: [Character: Character]] = [:]
    @Locked private var remapCacheFinal:   [String: [Character: Character]] = [:]

    /// Which physical/virtual keyboard variant the user has selected.
    /// Values: "phonetic" (standard), "et_41" (ETEN 41-key), "et26" (ETEN 26-key), "hsu" (HSU).
    @Locked var phoneticKeyboardType: String = "phonetic" {
        didSet {
            if phoneticKeyboardType != oldValue {
                remapCacheInitial.removeAll()
                remapCacheFinal.removeAll()
            }
        }
    }

    // MARK: - Constants (mirrors Android's LimeDB constants)
    static let INITIAL_RESULT_LIMIT = 15   // shared with SearchServer related two-stage
    static let FINAL_RESULT_LIMIT = 210
    /// The same number as in lime-core (LONGEST_INPUT) and in LIME for Android: sentences are normal in LIME 7.
    private static let COMPOSING_CODE_LENGTH_LIMIT = 200

    // Phonetic key mappings (mirrors Android's static fields)
    private static let BPMF_KEY = "1qaz2wsx3edc4rfv5tgb6yhn7ujm8ik,9ol.0p;/-"
    private static let BPMF_CHAR = "ㄅ|ㄆ|ㄇ|ㄈ|ㄉ|ㄊ|ㄋ|ㄌ|ˇ|ㄍ|ㄎ|ㄏ|ˋ|ㄐ|ㄑ|ㄒ|ㄓ|ㄔ|ㄕ|ㄖ|ˊ|ㄗ|ㄘ|ㄙ|˙|ㄧ|ㄨ|ㄩ|ㄚ|ㄛ|ㄜ|ㄝ|ㄞ|ㄟ|ㄠ|ㄡ|ㄢ|ㄣ|ㄤ|ㄥ|ㄦ"
    private static let CJ_KEY   = "qwertyuiopasdfghjklzxcvbnm"
    private static let CJ_CHAR  = "手|田|水|口|廿|卜|山|戈|人|心|日|尸|木|火|土|竹|十|大|中|重|難|金|女|月|弓|一"
    // EZ (輕鬆輸入法) key→radical map. The 46 character roots from the shipped ez.limedb
    // im config; symbol/punctuation keys (which carry fullwidth-symbol labels, not roots)
    // are omitted.
    private static let EZ_KEY   = "',-./0123456789;=abcdefghijklmnopqrstuvwxyz[\\`"
    private static let EZ_CHAR  = "⺃|⼃|儿|㇏|⼛|鳥|⼁|車|糸|言|貝|雨|⼧|八|耳|寸|母|日|月|金|木|水|火|土|竹|戈|十|大|中|一|弓|人|心|手|口|尸|廾|山|女|田|乂|⼂|辶|⼕|的|厂"
    private static let DAYI_KEY  = "1234567890qwertyuiopasdfghjkl;zxcvbnm,./"
    private static let DAYI_CHAR = "言|牛|目|四|王|門|田|米|足|金|石|山|一|工|糸|火|艸|木|口|耳|人|革|日|土|手|鳥|月|立|女|虫|心|水|鹿|禾|馬|魚|雨|力|舟|竹"
    private static let ARRAY_KEY  = "qazwsxedcrfvtgbyhnujmik,ol.p;/"
    private static let ARRAY10_KEY = "1234567890"
    // Arrow glyphs (⇡/⇣) match the array keyboard layout in lime_array.xml.
    private static let ARRAY_CHAR = "1⇡|1-|1⇣|2⇡|2-|2⇣|3⇡|3-|3⇣|4⇡|4-|4⇣|5⇡|5-|5⇣|6⇡|6-|6⇣|7⇡|7-|7⇣|8⇡|8-|8⇣|9⇡|9-|9⇣|0⇡|0-|0⇣"
    // DB 105 prep: array/phonetic default `imkeys`/`imkeynames` written into the `im` table
    // on import/backfill. Distinct from ARRAY_KEY/ARRAY_CHAR and BPMF_KEY/BPMF_CHAR above —
    // those are the runtime physical-key→radical maps used by keyToKeyName/imKeysForTable —
    // these are the stored-metadata defaults (verified NOT identical to the runtime maps),
    // so they get their own constants rather than reusing ARRAY_KEY/ARRAY_CHAR/BPMF_KEY/BPMF_CHAR.
    // Single source of truth for both applyDefaultMetadataForStandardIM (import path) and
    // ensureStandardIMKeyMetadata (restore-backfill path, LIME_DB_105.md).
    private static let ARRAY_IMKEYS = "abcdefghijklmnopqrstuvwxyz./;,?*#1#2#3#4#5#6#7#8#9#0"
    private static let ARRAY_IMKEYNAMES = "1-|5⇣|3⇣|3-|3⇡|4-|5-|6-|8⇡|7-|8-|9-|7⇣|6⇣|9⇡|0⇡|1⇡|4⇡|2-|5⇡|7⇡|4⇣|2⇡|2⇣|6⇡|1⇣|9⇣|0⇣|0-|8⇣|？|＊|1|2|3|4|5|6|7|8|9|0"
    private static let BPMF_IMKEYS = ",-./0123456789;abcdefghijklmnopqrstuvwxyz'[]\\=<>?:\"{}|~!@#$%^&*()_+"
    private static let BPMF_IMKEYNAMES = "ㄝ|ㄦ|ㄡ|ㄥ|ㄢ|ㄅ|ㄉ|ˇ|ˋ|ㄓ|ˊ|˙|ㄚ|ㄞ|ㄤ|ㄇ|ㄖ|ㄏ|ㄎ|ㄍ|ㄑ|ㄕ|ㄘ|ㄛ|ㄨ|ㄜ|ㄠ|ㄩ|ㄙ|ㄟ|ㄣ|ㄆ|ㄐ|ㄋ|ㄔ|ㄧ|ㄒ|ㄊ|ㄌ|ㄗ|ㄈ|、|「|」|＼|＝|，|。|？|：|；|『|』|│|～|！|＠|＃|＄|％|︿|＆|＊|（|）|－|＋"
    private static let IM_CODES = [
        "custom", "cj", "scj", "cj5", "ecj", "dayi", "phonetic", "ez",
        "array", "array10", "wb", "hs", "pinyin", "cj4"
    ]
    private static let IM_FULL_NAMES = [
        "自建輸入法", "倉頡輸入法", "快倉輸入法", "倉頡五代輸入法", "速成輸入法",
        "大易輸入法", "注音輸入法", "輕鬆輸入法", "行列輸入法", "行列10輸入法",
        "筆順五碼輸入法", "華象直覺輸入法", "拼音輸入法", "四碼倉頡輸入法"
    ]
    // MARK: - Initializer

    /// Opens (or creates) lime.db at the given path.
    init(path: String, tracksHotLearning: Bool = false) throws {
        databasePath = path
        self.tracksHotLearning = tracksHotLearning
        var config = Configuration()
        // Another connection may write at this moment. Without both, a word that the user picks then is lost:
        // SQLite does not wait when a transaction that began with reading wants to write.
        config.busyMode = .timeout(1)
        config.defaultTransactionKind = .immediate
        // As on Android. GRDB switches them on, and then the use of an emoji that is not in emoji_data is not counted. emoji_user is
        // the only table with a foreign key.
        config.foreignKeysEnabled = false
        config.prepareDatabase { db in
            try db.execute(sql: "PRAGMA journal_mode = WAL")
            try db.execute(sql: "PRAGMA cache_size = -4096")   // 4 MB page cache
            try db.execute(sql: "PRAGMA mmap_size = 8388608")  // 8 MB mmap — skips pread() for cold page reads
        }
        dbQueue = try ReplaceableDatabaseQueue { [config] in try DatabaseQueue(path: path, configuration: config) }
        ldSearch = LdSearch(dbQueue) { LimeDB._databaseOnHold }
        ldSearch.raiseScore = { [weak self] in try self?.raiseScore($0) ?? false }
        dbQueue.onClose = { [weak ldSearch] in ldSearch?.close() }
        dbQueue.onWrite = { [weak ldSearch] in ldSearch?.tableChanged($0) }
        LimeDB.emojiChanged()
        try migrate()
        ldSearch.noteData()
    }

    // MARK: - Schema Migration

    // Current schema version (mirrors Android DB_VERSION = 105).
    private static let CURRENT_DB_VERSION = DatabaseFile.currentVersion
    private static let EMOJI_TABLE_DATA = "emoji_data"
    private static let EMOJI_TABLE_FTS = "emoji_fts"
    private static let EMOJI_TABLE_USER = "emoji_user"
    // DatabaseFile compares these with the tables in a file. Every version for iOS has the same ones.
    static let createIm = """
        CREATE TABLE IF NOT EXISTS im (
            _id        INTEGER PRIMARY KEY AUTOINCREMENT,
            code       TEXT,
            title      TEXT,
            desc       TEXT,
            keyboard   TEXT,
            disable    BOOLEAN,
            selkey     TEXT,
            endkey     TEXT,
            spacestyle TEXT
        )
        """
    static let createKeyboard = """
        CREATE TABLE IF NOT EXISTS keyboard (
            _id            INTEGER PRIMARY KEY AUTOINCREMENT,
            code           TEXT,
            name           TEXT,
            desc           TEXT,
            type           TEXT,
            image          TEXT,
            imkb           TEXT,
            imshiftkb      TEXT,
            engkb          TEXT,
            engshiftkb     TEXT,
            symbolkb       TEXT,
            symbolshiftkb  TEXT,
            defaultkb      TEXT,
            defaultshiftkb TEXT,
            extendedkb     TEXT,
            extendedshiftkb TEXT,
            disable        BOOLEAN DEFAULT 0
        )
        """

    private func migrate() throws {
        // Another connection may write for a long time. So look first, and ask for the write lock only if something is missing.
        let isComplete = try dbQueue.read { db in
            try Int.fetchOne(db, sql: "PRAGMA user_version") ?? 0 >= LimeDB.CURRENT_DB_VERSION
                && Int.fetchOne(db, sql: """
                    SELECT COUNT(*) FROM sqlite_master WHERE name IN
                        ('im', 'related', 'related_idx_pword', 'related_idx_cword', 'keyboard', 'custom')
                    """) == 6
        }
        guard !isComplete else { return }
        try dbQueue.write { db in
            try db.execute(sql: LimeDB.createIm)
            try db.execute(sql: """
                CREATE TABLE IF NOT EXISTS related (
                    _id       INTEGER PRIMARY KEY AUTOINCREMENT,
                    pword     TEXT,
                    cword     TEXT,
                    basescore INTEGER DEFAULT 0,
                    score     INTEGER DEFAULT 0
                )
            """)
            try db.execute(sql: "CREATE INDEX IF NOT EXISTS related_idx_pword ON related (pword)")
            try db.execute(sql: "CREATE INDEX IF NOT EXISTS related_idx_cword ON related (cword)")
            try db.execute(sql: LimeDB.createKeyboard)
            try db.execute(sql: """
                CREATE TABLE IF NOT EXISTS custom (
                    _id       INTEGER PRIMARY KEY AUTOINCREMENT,
                    code      TEXT,
                    word      TEXT,
                    score     INTEGER DEFAULT 0,
                    basescore INTEGER DEFAULT 0,
                    code3r    TEXT
                )
            """)
            // Versioned upgrade path (mirrors Android onUpgrade — version 102)
            try upgradeIfNeeded(db)
        }
    }

    /// Apply incremental schema upgrades for existing DBs older than CURRENT_DB_VERSION.
    /// Mirrors Android LimeDB.onUpgrade(db, oldVersion, newVersion).
    private func upgradeIfNeeded(_ db: Database) throws {
        let version = try Int.fetchOne(db, sql: "PRAGMA user_version") ?? 0
        guard version < LimeDB.CURRENT_DB_VERSION else { return }

        // Fix related table column names if created with wrong names (base_score/user_score).
        // This covers any device that ran the app before the DDL was corrected.
        let relatedCols = try Row.fetchAll(db, sql: "PRAGMA table_info(related)").map {
            $0["name"] as String? ?? "" }
        if relatedCols.contains("user_score"), relatedCols.contains("score"), !relatedCols.contains("basescore") {
            // The oldest layout: score is the supplied number.
            try db.execute(sql: "ALTER TABLE related RENAME COLUMN score TO basescore")
        }
        if relatedCols.contains("base_score") {
            try db.execute(sql: "ALTER TABLE related RENAME COLUMN base_score TO basescore")
        }
        if relatedCols.contains("user_score") {
            try db.execute(sql: "ALTER TABLE related RENAME COLUMN user_score TO score")
        }

        // Version < 102: add basescore column to mapping tables if missing;
        //                insert wb and hs rows into keyboard table if absent.
        if version < 102 {
            // Add basescore column to every mapping table that is missing it
            let mappingTables = ["custom", "phonetic", "wb", "cj", "cj4", "array", "dayi", "ez",
                                 "hs", "et26", "et_41", "hsu", "scj", "ecj", "pinyin",
                                 "imtable2","imtable3","imtable4","imtable5","imtable6",
                                 "imtable7","imtable8","imtable9","imtable10"]
            for t in mappingTables {
                guard (try? Int.fetchOne(db,
                    sql: "SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name=?",
                    arguments: [t]) ?? 0) ?? 0 > 0 else { continue }
                let cols = try Row.fetchAll(db, sql: "PRAGMA table_info(\(t))").map {
                    $0["name"] as String? ?? "" }
                if !cols.contains("basescore") {
                    try db.execute(sql: "ALTER TABLE \(t) ADD COLUMN basescore INTEGER DEFAULT 0")
                }
            }
            // Insert default wb and hs keyboard rows if absent
            for code in ["wb", "hs"] {
                let exists = (try? Int.fetchOne(db,
                    sql: "SELECT COUNT(*) FROM keyboard WHERE code = ?",
                    arguments: [code]) ?? 0) ?? 0
                if exists == 0 {
                    try db.execute(sql: """
                        INSERT INTO keyboard (code, name, desc, type, image,
                            imkb, imshiftkb, engkb, engshiftkb,
                            symbolkb, symbolshiftkb, defaultkb, defaultshiftkb,
                            extendedkb, extendedshiftkb, disable)
                        VALUES (?, ?, ?, 'phone', '',
                            'lime_\(code)', 'lime_\(code)',
                            'lime_abc', 'lime_abc_shift',
                            'symbols1', 'symbols2',
                            '', '', '', '', 0)
                    """, arguments: [code, code.uppercased(), code.uppercased() + " 輸入法鍵盤"])
                }
            }
        }
        if version < 103 {
            try LimeDB.createEmojiTables(db)
        }
        if version < 104 {
            try LimeDB.ensureCj4Schema(db)
            try LimeDB.ensureTricodeSchema(db)
        }
        // DB 105 goal 2: the post-104 schema/keyboard repairs — previously run UNCONDITIONALLY
        // on every open — become a one-time, version-gated migration.
        // The branch runs the FULL idempotent schema set so that stamping user_version = 105
        // GUARANTEES the DB is complete. That guarantee (105 ⟺ complete) is what lets the
        // every-load net be removed: a restore of any pre-105 backup re-runs this via
        // init()->migrate(); the bundled seed ships at 104 so a fresh install completes here;
        // and no "stale 105" DB can exist because 105 is stamped only after this branch runs.
        if version < 105 {
            try LimeDB.createEmojiTables(db)
            try LimeDB.ensureCj4Schema(db)
            try LimeDB.ensureTricodeSchema(db)
            try LimeDB.ensureComputerNumKeyboard(db)
            try LimeDB.ensureCangjieSemicolonKeyboards(db)
            try LimeDB.ensureLimeNumSym2Keyboard(db)
            try LimeDB.ensureStandardIMKeyMetadata(db)
        }
        // Stamp the new version (only after the branch above completes → 105 ⟺ complete).
        try db.execute(sql: "PRAGMA user_version = \(LimeDB.CURRENT_DB_VERSION)")
    }

    // MARK: - Connection Management (mirrors Android openDBConnection / hold mechanism)

    /// Always returns true on iOS — GRDB manages the connection pool.
    @discardableResult
    func openDBConnection(_ forceReload: Bool = false) -> Bool {
        return true
    }

    /// LIME DB 105 IM-load-time fallback: backfills `imkeys`/`imkeynames` for a single
    /// standard table, scoped to `table`. The migration only runs at open/after
    /// restore/after factory reset, not mid-session, so a restore that populates a table in
    /// an already-open, already-current database can be followed by an export/render before
    /// the next one — this call closes that gap. Opens its own
    /// `dbQueue.write` (NOT nested — safe to call from a host-app context such as
    /// `SetupImController.exportIMAsText`); no-op when the table already has metadata, so
    /// it is safe to call on every load. Host-only: never call from the keyboard extension.
    func ensureStandardIMKeyMetadata(forTable table: String) {
        do {
            try dbQueue.write { db in
                try LimeDB.ensureStandardIMKeyMetadata(db, table: table)
            }
        } catch {
            NSLog("LimeDB ensureStandardIMKeyMetadata(forTable:) failed: \(error)")
        }
    }

    func repairKeyboardCatalogIfNeeded(from bundledDatabaseURL: URL) {
        guard !checkDBConnection() else { return }
        do {
            let hasPhonetic = { (db: Database) in
                (try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM keyboard WHERE code = 'phonetic'") ?? 0) > 0
            }
            guard try !dbQueue.read(hasPhonetic) else { return }
            // Not with ATTACH: a write then also locks the file of the package, and iOS refuses that ("disk I/O error").
            let columns = """
                code, name, desc, type, image, imkb, imshiftkb, engkb, engshiftkb, symbolkb, symbolshiftkb, defaultkb, defaultshiftkb,
                extendedkb, extendedshiftkb, disable
                """
            var configuration = Configuration()
            configuration.readonly = true
            let package = try DatabaseQueue(path: bundledDatabaseURL.path, configuration: configuration)
            defer { try? package.close() }
            let keyboards = try package.read { db in
                try db.tableExists("keyboard") ? Row.fetchAll(db, sql: "SELECT \(columns) FROM keyboard").map { Array($0.databaseValues) } : []
            }
            guard !keyboards.isEmpty else { return }
            try dbQueue.write { db in
                guard try !hasPhonetic(db) else { return }
                try db.execute(sql: "DELETE FROM keyboard")
                let places = Array(repeating: "?", count: keyboards[0].count).joined(separator: ",")
                let insert = try db.makeStatement(sql: "INSERT INTO keyboard(\(columns)) VALUES(\(places))")
                for keyboard in keyboards { try insert.execute(arguments: StatementArguments(keyboard)) }
                try LimeDB.ensureComputerNumKeyboard(db)
                try LimeDB.ensureCangjieSemicolonKeyboards(db)
                try LimeDB.ensureLimeNumSym2Keyboard(db)
            }
        } catch {
            NSLog("LimeDB keyboard catalog repair failed: \(error)")
        }
    }

    /// Parse a column that may be stored as either TEXT ("true"/"false") or
    /// INTEGER (0/1) — some legacy Android schemas mix both in the same column.
    /// Reading as a Swift-typed subscript crashes on the mismatched storage
    /// class, so this helper takes a DatabaseValue and handles every case.
    static func parseBoolFlag(_ value: DatabaseValue) -> Bool {
        switch value.storage {
        case .null:
            return false
        case .int64(let n):
            return n != 0
        case .double(let d):
            return d != 0
        case .string(let s):
            let t = s.lowercased()
            return t == "true" || t == "1"
        case .blob:
            return false
        }
    }

    func holdDBConnection() {
        LimeDB._databaseOnHold = true
    }

    func unHoldDBConnection() {
        LimeDB._databaseOnHold = false
    }

    func isDatabaseOnHold() -> Bool {
        return LimeDB._databaseOnHold
    }

    func closeForReplacement() throws {
        try dbQueue.close()
    }

    /// Runs the work while the file is closed. A write that has started ends first, and a later one waits and then goes
    /// into the new file. This `LimeDB` stays in use.
    func whileClosed(_ work: () throws -> Void) throws {
        // After an error too, because the work can have changed the file before it.
        defer { LimeDB.emojiChanged() }
        try dbQueue.whileClosed(work)
        resetCache()
    }

    /// For work with own connections to this file. `whileClosed` waits for its end.
    func whileFileStays<T>(_ work: () throws -> T) rethrows -> T {
        try dbQueue.gate.use(work)
    }

    func isOpen() -> Bool {
        (try? dbQueue.read { _ in }) != nil
    }

    func needsFirstStart() throws -> Bool {
        try dbQueue.read { try FirstStart.isNeeded($0) || FirstStart.needsWords($0) }
    }

    /// Returns true if DB is unavailable (on hold). Mirrors Android's checkDBConnection().
    /// On the main thread returns immediately (matches Android's Looper.getMainLooper() check).
    /// On background threads waits up to 5 seconds (50 × 100 ms) for the hold to be released.
    private func checkDBConnection() -> Bool {
        guard LimeDB._databaseOnHold else { return false }
        guard !Thread.isMainThread else { return true }
        for _ in 0..<50 {
            Thread.sleep(forTimeInterval: 0.1)
            if !LimeDB._databaseOnHold { return false }
        }
        return true
    }

    // MARK: - Table Name

    func setTableName(_ name: String) {
        currentTableName = name
    }

    func getTableName() -> String {
        return currentTableName
    }

    // MARK: - Filename (used by importTxtTable in Android — passthrough on iOS)

    func setFilename(_ file: URL?) {
        // iOS importTxtFile takes path directly; this is kept for API compatibility
    }

    // MARK: - Progress / State

    func setFinish(_ value: Bool) {
        _finishFlag = value
    }

    func getCountImported() -> Int {
        return _countImported
    }

    func getProgressPercentageDone() -> Int {
        return _progressPercentageDone
    }

    /// ETEN 26 and HSU keys can each mean two symbols. LD is not supported on them.
    static func isDualCodeKeyboard(_ type: String) -> Bool {
        type.hasPrefix("eten26") || type == "et26" || type.hasPrefix("hsu")
    }

    // MARK: - Table Name Validation

    func isValidTableName(_ name: String?) -> Bool {
        guard let name = name, !name.isEmpty else { return false }
        let valid: Set<String> = [
            "array", "array10", "cj", "cj4", "cj5", "custom", "dayi", "ecj", "ez",
            "hs", "phonetic", "pinyin", "scj", "tricode", "wb",
            "imtable2", "imtable3", "imtable4", "imtable5",
            "imtable6", "imtable7", "imtable8", "imtable9", "imtable10",
            "related", "im", "keyboard"
        ]
        if valid.contains(name) { return true }
        if name.hasSuffix("_user") {
            let base = String(name.dropLast(5))
            return valid.contains(base)
        }
        return false
    }

    // MARK: - Table Utilities

    func tableExists(_ name: String) -> Bool {
        (try? dbQueue.read { db in
            try Int.fetchOne(db,
                sql: "SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name=?",
                arguments: [name]) ?? 0
        }) ?? 0 > 0
    }

    func tableHasData(_ name: String) -> Bool {
        guard tableExists(name) else { return false }
        return (try? dbQueue.read { db in
            try Int.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM \(name) LIMIT 1)") ?? 0
        }) ?? 0 > 0
    }

    private func ensureLearnOutbox(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE IF NOT EXISTS learn_outbox (
                tbl          TEXT    NOT NULL,
                k1           TEXT    NOT NULL,
                k2           TEXT    NOT NULL,
                observed_rev INTEGER NOT NULL,
                version      INTEGER NOT NULL,
                PRIMARY KEY (tbl, k1, k2)
            ) WITHOUT ROWID
            """)
    }

    private func appliedRevision(for table: String, db: Database) throws -> Int {
        let hasMeta = try Int.fetchOne(db, sql: """
            SELECT COUNT(*) FROM sqlite_master
            WHERE type = 'table' AND name = 'sync_meta'
            """) ?? 0
        guard hasMeta > 0 else { return 0 }
        let raw = try String.fetchOne(db, sql: "SELECT value FROM sync_meta WHERE key = ?",
                                      arguments: ["rev:\(table)"])
        return raw.flatMap(Int.init) ?? 0
    }

    private func journalHotLearning(_ db: Database, table: String, k1: String, k2: String) throws {
        guard tracksHotLearning, !k1.isEmpty, !k2.isEmpty else { return }
        try ensureLearnOutbox(db)
        let revision = try appliedRevision(for: table, db: db)
        try db.execute(sql: """
            INSERT INTO learn_outbox(tbl, k1, k2, observed_rev, version)
            VALUES (?, ?, ?, ?, 1)
            ON CONFLICT(tbl, k1, k2) DO UPDATE SET
                observed_rev = excluded.observed_rev,
                version = learn_outbox.version + 1
            """, arguments: [table, k1, k2, revision])
    }

    // MARK: - Core CRUD (mirrors Android's countRecords / addRecord / updateRecord / deleteRecord)

    /// COUNT(*) with optional WHERE clause. Returns 0 on error.
    func countRecords(_ table: String, _ whereClause: String?, _ whereArgs: [String]?) -> Int {
        guard !checkDBConnection() else { return 0 }
        guard isValidTableName(table) else { return 0 }
        guard tableExists(table) else { return 0 }
        var sql = "SELECT COUNT(*) AS count FROM \(table)"
        if let wc = whereClause, !wc.isEmpty {
            sql += " WHERE \(wc)"
        }
        let args: StatementArguments = whereArgs.map { StatementArguments($0) } ?? StatementArguments()
        return (try? dbQueue.read { db in
            try Int.fetchOne(db, sql: sql, arguments: args) ?? 0
        }) ?? 0
    }

    /// INSERT a row using a [String: Any] values dict. Returns rowid or -1 on error.
    @discardableResult
    func addRecord(_ table: String, _ values: [String: Any?]) -> Int64 {
        guard !checkDBConnection() else { return -1 }
        guard isValidTableName(table) else { return -1 }
        let cols = values.keys.joined(separator: ", ")
        let placeholders = values.keys.map { _ in "?" }.joined(separator: ", ")
        let sql = "INSERT INTO \(table) (\(cols)) VALUES (\(placeholders))"
        let args = StatementArguments(values.values.map { DatabaseValue(value: $0) })
        return (try? dbQueue.write { db in
            try db.execute(sql: sql, arguments: args)
            return db.lastInsertedRowID
        }) ?? -1
    }

    /// UPDATE rows. Returns affected count or -1 on error.
    @discardableResult
    func updateRecord(_ table: String, _ values: [String: Any?],
                      _ whereClause: String?, _ whereArgs: [String]?) -> Int {
        guard !checkDBConnection() else { return -1 }
        guard isValidTableName(table) else { return -1 }
        let setClauses = values.keys.map { "\($0) = ?" }.joined(separator: ", ")
        var sql = "UPDATE \(table) SET \(setClauses)"
        var allArgs: [DatabaseValue] = values.values.map { DatabaseValue(value: $0) }
        if let wc = whereClause, !wc.isEmpty {
            sql += " WHERE \(wc)"
            allArgs += (whereArgs ?? []).map { DatabaseValue(value: $0) }
        }
        return (try? dbQueue.write { db in
            try db.execute(sql: sql, arguments: StatementArguments(allArgs))
            return db.changesCount
        }) ?? -1
    }

    /// DELETE rows. Returns affected count or -1 on error.
    @discardableResult
    func deleteRecord(_ table: String, _ whereClause: String?, _ whereArgs: [String]?) -> Int {
        guard !checkDBConnection() else { return -1 }
        guard isValidTableName(table) else { return -1 }
        var sql = "DELETE FROM \(table)"
        var args: StatementArguments = []
        if let wc = whereClause, !wc.isEmpty {
            sql += " WHERE \(wc)"
            args = StatementArguments(whereArgs ?? [])
        }
        return (try? dbQueue.write { db in
            try db.execute(sql: sql, arguments: args)
            return db.changesCount
        }) ?? -1
    }

    // MARK: - Atomic cold editor and lifecycle mutations

    private struct StagedMappingRow {
        let code: String
        let word: String
        let score: Int
        let baseScore: Int
    }

    private struct StagedIMRow {
        let title: String?
        let desc: String?
        let keyboard: String?
        let disable: Int
        let selkey: String
        let endkey: String
        let spacestyle: String
    }

    private struct StagedTablePayload {
        let rows: [StagedMappingRow]
        let imRows: [StagedIMRow]
        /// The rows of all earlier supplied tables that this one does not have, as `key`. Only the common tables of DIME and LIME have this list. It
        /// never goes into lime.db.
        let oldRows: Set<String>?

        static func key(_ code: String, _ word: String) -> String { code.lowercased() + "\0" + word }
    }

    func performEditorMutation(_ mutation: EditorMutation) throws -> EditorMutationResult {
        guard !checkDBConnection() else { throw DBServerError.datasourceUnavailable }
        if keepsPairsInCore, let result = try changePairs(mutation) { return result }
        if case let .updateMapping(table, id, old, code, word) = mutation { return try changeMapping(table: table, id: id, code: code, word: word, old: old) }
        #if DEBUG
        _beforePairWriteForTesting?()
        #endif
        var isOfPairs = false
        switch mutation {
        case .addRelated, .updateRelated, .deleteRelated, .clearTable("related"): isOfPairs = true
        default: break
        }
        let result = try dbQueue.write { db -> EditorMutationResult? in
            // The first start can have read `related` since the question above.
            if isOfPairs, try pairsAreInCore(db) { return nil }
            try ensureColdIntentTables(db)
            switch mutation {
            case let .addMapping(table, code, word):
                return try addMapping(table: table, code: code, word: word, db: db)
            case .updateMapping: throw DBServerError.invalidEditorMutation("only in changeMapping")
            case let .deleteMapping(table, id, old):
                return try deleteMapping(table: table, id: id, old: old, db: db)
            case let .addRelated(parentWord, childWord):
                return try addRelated(parentWord: parentWord, childWord: childWord, db: db)
            case let .updateRelated(id, old, parentWord, childWord):
                return try updateRelated(id: id, old: old, parentWord: parentWord, childWord: childWord, db: db)
            case let .deleteRelated(id, old):
                return try deleteRelated(id: id, old: old, db: db)
            case let .clearTable(table):
                return try clearEditorTable(table, db: db)
            }
        }
        if let result { return result }
        guard let result = try changePairs(mutation) else { throw DBServerError.datasourceUnavailable }
        return result
    }

    // MARK: The pairs of the user

    /// lime-core has the pairs of the user: their uses in `ngram` and the decisions of the user in `pair_decision`. The table `related` then
    /// has only what LIME 6 or an import wrote, and the first start brings it to lime-core. The same as on Android.
    var keepsPairsInCore: Bool {
        Self.givesNextWords && learnsWithLimeCore && !checkDBConnection() && (try? dbQueue.read(FirstStart.canSearch)) == true
    }

    /// `keepsPairsInCore` inside a write
    private func pairsAreInCore(_ db: Database) throws -> Bool {
        guard Self.givesNextWords, learnsWithLimeCore else { return false }
        return try FirstStart.canSearch(db)
    }

    private var live: URL { URL(fileURLWithPath: dbPath()) }

    private func allPairs() -> [LimePairs.Pair] {
        do {
            return try LimePairs.list(in: live)
        } catch {
            NSLog("LimeDB: the pairs of the user cannot be read: %@", "\(error)")
            return []
        }
    }

    /// The pairs that the user used or added. The largest number of uses is first.
    private func pairsOfUser() -> [LimePairs.Pair] {
        allPairs().filter { !$0.isRemoved }.enumerated().sorted { ($1.element.uses, $0.offset) < ($0.element.uses, $1.offset) }.map(\.element)
    }

    /// One page for the management. `start` is the start of the first text or of both texts, or empty.
    private func pageOfPairs(_ start: String?, _ maximum: Int, _ offset: Int) -> [Related] {
        let wanted = start?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let found = pairsOfUser().filter { wanted.isEmpty || ($0.first + $0.second).hasPrefix(wanted) }.enumerated().map {
            Related(id: Int64($0.offset + 1), parentWord: $0.element.first, childWord: $0.element.second, score: $0.element.uses, baseScore: 0)
        }
        return maximum > 0 ? Array(found.dropFirst(offset).prefix(maximum)) : found
    }

    /// The number of uses, or 0. lime-core has no function for one pair, and its complete list is too long for each commit.
    private func usesOf(_ first: String, _ second: String) -> Int {
        (try? dbQueue.read { try Int.fetchOne($0, sql: "SELECT userscore FROM ngram WHERE context=? AND word=?", arguments: [first, second]) }) ?? 0
    }

    /// The page of the related words. It has no number for a pair, because the uses make the order.
    /// - Returns: nil means that the change is in a table
    private func changePairs(_ mutation: EditorMutation) throws -> EditorMutationResult? {
        var removed: [(first: String, second: String)] = [], added: (first: String, second: String)?, isChanged = false
        let present = { [self] in allPairs().filter { !$0.isRemoved } }
        switch mutation {
        case let .addRelated(parent, child):
            try validateRelatedKey(parentWord: parent, childWord: child)
            guard !present().contains(where: { $0.first == parent && $0.second == child }) else {
                throw DBServerError.duplicateLogicalKey("\(parent)|\(child)")
            }
            added = (parent, child)
        case let .updateRelated(id, old, parent, child):
            try validateRelatedKey(parentWord: parent, childWord: child)
            guard let old, present().contains(where: { $0.first == old.parentWord && $0.second == old.childWord }) else {
                throw DBServerError.recordNotFound("\(id)")
            }
            guard (old.parentWord, old.childWord) != (parent, child) else { return EditorMutationResult(rowID: id, affectedRows: 0) }
            removed = [(old.parentWord, old.childWord)]
            added = (parent, child)
            isChanged = true
        case let .deleteRelated(id, old):
            // Also a pair that only the model has
            guard let old else { throw DBServerError.recordNotFound("\(id)") }
            removed = [(old.parentWord, old.childWord)]
        case .clearTable("related"):
            removed = present().map { ($0.first, $0.second) }
        case .addMapping, .updateMapping, .deleteMapping, .clearTable:
            return nil
        }
        // The new pair first: if lime-core refuses its texts, nothing changed. A changed pair keeps its uses.
        if let added {
            do {
                if isChanged {
                    try LimePicks.move("", from: removed[0], to: added, in: live)
                } else {
                    try LimePairs.allow(added.first, added.second, isNew: true, in: live)
                }
            } catch let error as LimeLd.Failure where error.code == Int(LIME_ARGUMENT) {
                throw DBServerError.invalidEditorMutation("no text for a pair")
            }
        }
        if case .clearTable = mutation {
            try LimePairs.clear(in: live)
        } else if !isChanged {
            for pair in removed { try LimePairs.remove(pair.first, pair.second, in: live) }
        }
        try dbQueue.write { db in
            try ensureColdIntentTables(db)
            // An old row must not look like one of a later import.
            for pair in removed { try db.execute(sql: "DELETE FROM related WHERE pword=? AND cword=?", arguments: [pair.first, pair.second]) }
            // So the app publishes a copy, and the keyboard takes the decisions from it. It accepts no new number without a reason.
            let revision = try bumpTableRevision("related", db: db)
            if case .clearTable = mutation {
                try writeTableFence(table: "related", action: .clear, revision: revision, db: db)
                try deleteSupersededRowFences(table: "related", revision: revision, db: db)
            } else {
                for pair in removed {
                    try writeRowFence(table: "related", k1: pair.first, k2: pair.second, action: .delete, revision: revision, db: db)
                }
            }
            if let added {
                try writeRowFence(table: "related", k1: added.first, k2: added.second, action: .upsert, revision: revision, db: db)
            }
        }
        return EditorMutationResult(rowID: nil, affectedRows: max(removed.count, 1))
    }

    /// What the user deleted. An import with such a pair brings it back, see `allowImported`.
    private func removedPairs() -> [LimePairs.Pair] { keepsPairsInCore ? allPairs().filter(\.isRemoved) : [] }

    private func allowImported(_ removed: [LimePairs.Pair]) {
        for pair in removed {
            do {
                let isThere = try dbQueue.read {
                    try Bool.fetchOne($0, sql: "SELECT EXISTS(SELECT 1 FROM related WHERE pword=? AND cword=?)", arguments: [pair.first, pair.second])
                }
                if isThere == true { try LimePairs.allow(pair.first, pair.second, isNew: false, in: live) }
            } catch {
                NSLog("LimeDB: an imported pair stays deleted: %@", "\(error)")
            }
        }
    }

    /// - Parameter phoneticType: the type of 注音 that the user has chosen. An imported 注音 table gets a layout that fits it.
    /// - Parameter keepsRowsOfUser: for a host without a keyboard process of its own, as the Mac. With `preserveLearning`
    ///   the picked rows go to `<table>_user` and back in the same transaction, as `TableSyncEngine` does on the iPhone.
    func performTableLifecycleMutation(_ mutation: TableLifecycleMutation, phoneticType: String,
                                       keepsRowsOfUser: Bool = false) throws {
        guard !checkDBConnection() else { throw DBServerError.datasourceUnavailable }
        switch mutation {
        case let .replaceFromStaging(table, stagingDatabaseURL, sourceTable, preserveLearning, _):
            let payload = try readStagedTablePayload(stagingDatabaseURL,
                                                     table: table,
                                                     sourceTable: sourceTable)
            let forgot = try dbQueue.write { db -> Bool in
                try ensureColdIntentTables(db)
                if keepsRowsOfUser && preserveLearning { try TableSyncEngine.addUserRecordsToBackup(table, in: db) }
                try replaceTableFromPayload(table: table,
                                            payload: payload,
                                            preserveLearning: preserveLearning,
                                            db: db)
                if keepsRowsOfUser && preserveLearning {
                    try TableSyncEngine.restoreUserRecords(table, observedRevision: nil, in: db)
                }
                // Also the table whose removal could not forget its rows yet.
                let forgets = try !preserveLearning || LimePicks.isWaiting(table, in: db)
                if forgets { try forgetPicks(of: table, db: db) }
                if table == "phonetic" { try fitPhoneticLayout(to: phoneticType, db: db) }
                return forgets
            }
            createCodeIndexes([table])
            if forgot && learnsWithLimeCore { LimePicks.dataChanged(in: live) }
            tableDecided(table, removed: false)
        case let .delete(table, preserveLearning, _):
            try dbQueue.write { db in
                try ensureColdIntentTables(db)
                if keepsRowsOfUser && preserveLearning { try TableSyncEngine.addUserRecordsToBackup(table, in: db) }
                try deleteLifecycleTable(table: table,
                                         preserveLearning: preserveLearning,
                                         db: db)
                if !preserveLearning {
                    try db.execute(sql: "DROP TABLE IF EXISTS \(table)_user")
                    try LimePicks.forgetLater(table, in: db)
                }
            }
            forgetWaitingTables()
            tableDecided(table, removed: true)
        }
    }

    /// The learned rows of each removed table that still wait, see `LimePicks.forgetLater`.
    func forgetWaitingTables() {
        guard learnsWithLimeCore, !checkDBConnection() else { return }
        LimePicks.forgetWaiting(dbQueue, at: live)
    }

    /// The user installed or removed an input method, and the change is in the file. The other devices of the user follow this.
    private func tableDecided(_ table: String, removed: Bool) {
        guard learnsWithLimeCore, isValidTableName(table), table != "related" else { return }
        LimePicks.decide(table, removed: removed, in: live)
    }

    /// The new table must not get the order of the old one, also not from the words that an earlier removal kept.
    private func forgetPicks(of table: String, db: Database) throws {
        try db.execute(sql: "DROP TABLE IF EXISTS \(table)_user")
        try LimePicks.forget(table, in: db)
    }

    /// Changes of the editor or a restored database that the keyboard cannot see yet.
    func hasPendingEditorChanges() throws -> Bool { try dbQueue.read(LastPublication.isBehind) }

    private func addMapping(table: String, code: String, word: String,
                            db: Database) throws -> EditorMutationResult {
        try validateMappingKey(table: table, code: code, word: word)
        try ensureMappingTable(table, db: db)
        guard try logicalMappingCount(table: table, code: code, word: word, db: db) == 0 else {
            throw DBServerError.duplicateLogicalKey("\(code)|\(word)")
        }
        if table == "phonetic" {
            let noTone = code.replacingOccurrences(of: "[3467 ]",
                                                   with: "",
                                                   options: .regularExpression)
            try db.execute(sql: """
                INSERT INTO \(table) (code, word, score, basescore, code3r)
                VALUES (?, ?, 0, 0, ?)
                """, arguments: [code, word, noTone])
        } else {
            try db.execute(sql: """
                INSERT INTO \(table) (code, word, score, basescore)
                VALUES (?, ?, 0, 0)
                """, arguments: [code, word])
        }
        let rowID = db.lastInsertedRowID
        let revision = try bumpTableRevision(table, db: db)
        try writeRowFence(table: table, k1: code, k2: word, action: .upsert, revision: revision, db: db)
        return EditorMutationResult(rowID: rowID, affectedRows: 1)
    }

    /// Input without tones is searched with this code (column code3r of the phonetic table).
    static func tonelessCode(_ code: String) -> String {
        code.replacingOccurrences(of: "[3467 ]", with: "", options: .regularExpression)
    }

    /// The picks of the row go with it. After the first start they are in `ngram`, and lime-core moves them. Before it, `score` has them.
    private func changeMapping(table: String, id: String, code: String, word: String, old: LimeRecord?) throws -> EditorMutationResult {
        let change = try dbQueue.write { db -> (result: EditorMutationResult, old: (String, String), picks: Int?, isInCore: Bool) in
            try ensureColdIntentTables(db)
            return try updateMapping(table: table, id: id, code: code, word: word, old: old, db: db)
        }
        guard change.isInCore, let picks = change.picks else { return change.result }
        do {
            try LimePicks.move(table, from: change.old, to: (code, word), in: live)
        } catch {
            // The next `lime_learning_update` brings the number to the new row.
            NSLog("LimeDB: the picks of a changed row wait: %@", "\(error)")
            try dbQueue.write { db in
                try db.execute(sql: "UPDATE \(table) SET score = max(coalesce(score, 0), ?) WHERE code = ? AND word = ?", arguments: [picks, code, word])
                try FirstStart.runAgain(in: db)
            }
        }
        return change.result
    }

    private func updateMapping(table: String, id: String, code: String, word: String, old: LimeRecord?,
                               db: Database) throws -> (EditorMutationResult, (String, String), Int?, Bool) {
        try validateMappingKey(table: table, code: code, word: word)
        guard let rowID = Int64(id) else { throw DBServerError.invalidEditorMutation("invalid row id") }
        try ensureMappingTable(table, db: db)
        let (oldCode, oldWord) = try wordOfMapping(table: table, id: id, old: old, db: db)

        let oldCount = try logicalMappingCount(table: table, code: oldCode, word: oldWord, db: db)
        let sameKey = oldCode == code && oldWord == word
        let newKeyVacant = try logicalMappingCount(table: table, code: code, word: word, db: db) == 0
        let isInCore = try learnsWithLimeCore && FirstStart.canSearch(db)
        var picks: Int?
        if !sameKey {
            picks = try Int.fetchOne(db, sql: """
                SELECT max(\(LimePicks.largest(table, row: "t", in: db))) FROM \(table) AS t WHERE (code = ? AND word = ?) OR (code = ? AND word = ?)
                """, arguments: [oldCode, oldWord, code, word])
        }
        if sameKey || newKeyVacant {
            try db.execute(sql: """
                UPDATE \(table)
                SET code = ?, word = ?, score = coalesce(?, score)
                WHERE code = ? AND word = ? AND word IS NOT NULL
                """, arguments: [code, word, isInCore ? nil : picks, oldCode, oldWord])
        } else {
            try db.execute(sql: "DELETE FROM \(table) WHERE code = ? AND word = ? AND word IS NOT NULL",
                           arguments: [oldCode, oldWord])
            try db.execute(sql: """
                UPDATE \(table)
                SET score = coalesce(?, score)
                WHERE code = ? AND word = ? AND word IS NOT NULL
                """, arguments: [isInCore ? nil : picks, code, word])
        }

        if table == "phonetic" {
            try db.execute(sql: "UPDATE phonetic SET code3r = ? WHERE code = ? AND word = ?",
                           arguments: [LimeDB.tonelessCode(code), code, word])
        }

        let revision = try bumpTableRevision(table, db: db)
        if !sameKey {
            try writeRowFence(table: table, k1: oldCode, k2: oldWord, action: .delete, revision: revision, db: db)
        }
        try writeRowFence(table: table, k1: code, k2: word, action: .upsert, revision: revision, db: db)
        return (EditorMutationResult(rowID: rowID, affectedRows: max(oldCount, db.changesCount)), (oldCode, oldWord), picks, isInCore)
    }

    private func wordOfMapping(table: String, id: String, old: LimeRecord?, db: Database) throws -> (String, String) {
        if let old {
            guard try logicalMappingCount(table: table, code: old.code, word: old.word, db: db) > 0 else {
                throw DBServerError.recordNotFound(id)
            }
            return (old.code, old.word)
        }
        guard let rowID = Int64(id) else { throw DBServerError.invalidEditorMutation("invalid row id") }
        guard let row = try Row.fetchOne(db, sql: "SELECT code, word FROM \(table) WHERE _id = ?", arguments: [rowID]),
              let code = row["code"] as String?, let word = row["word"] as String?, !code.isEmpty, !word.isEmpty else {
            throw DBServerError.recordNotFound(id)
        }
        return (code, word)
    }

    private func deleteMapping(table: String, id: String, old: LimeRecord?, db: Database) throws -> EditorMutationResult {
        guard isValidMappingEditorTable(table) else { throw LimeDBError.invalidTableName(table) }
        let (oldCode, oldWord) = try wordOfMapping(table: table, id: id, old: old, db: db)
        try db.execute(sql: "DELETE FROM \(table) WHERE code = ? AND word = ? AND word IS NOT NULL",
                       arguments: [oldCode, oldWord])
        let affected = db.changesCount
        let revision = try bumpTableRevision(table, db: db)
        try writeRowFence(table: table, k1: oldCode, k2: oldWord, action: .delete, revision: revision, db: db)
        return EditorMutationResult(rowID: nil, affectedRows: affected)
    }

    private func addRelated(parentWord: String, childWord: String,
                            db: Database) throws -> EditorMutationResult {
        try validateRelatedKey(parentWord: parentWord, childWord: childWord)
        guard try logicalRelatedCount(parentWord: parentWord, childWord: childWord, db: db) == 0 else {
            throw DBServerError.duplicateLogicalKey("\(parentWord)|\(childWord)")
        }
        try db.execute(sql: """
            INSERT INTO related (pword, cword, basescore, score)
            VALUES (?, ?, 0, 0)
            """, arguments: [parentWord, childWord])
        let rowID = db.lastInsertedRowID
        let revision = try bumpTableRevision("related", db: db)
        try writeRowFence(table: "related", k1: parentWord, k2: childWord,
                          action: .upsert, revision: revision, db: db)
        return EditorMutationResult(rowID: rowID, affectedRows: 1)
    }

    private func wordsOfRelated(id: Int64, old: Related?, db: Database) throws -> (String, String) {
        if let old {
            guard try logicalRelatedCount(parentWord: old.parentWord, childWord: old.childWord, db: db) > 0 else {
                throw DBServerError.recordNotFound("\(id)")
            }
            return (old.parentWord, old.childWord)
        }
        guard let row = try Row.fetchOne(db, sql: "SELECT pword, cword FROM related WHERE _id = ?", arguments: [id]),
              let parent = row["pword"] as String?, let child = row["cword"] as String?,
              !parent.isEmpty, !child.isEmpty else {
            throw DBServerError.recordNotFound("\(id)")
        }
        return (parent, child)
    }

    private func updateRelated(id: Int64, old: Related?, parentWord: String, childWord: String,
                               db: Database) throws -> EditorMutationResult {
        try validateRelatedKey(parentWord: parentWord, childWord: childWord)
        let (oldParent, oldChild) = try wordsOfRelated(id: id, old: old, db: db)
        let oldCount = try logicalRelatedCount(parentWord: oldParent, childWord: oldChild, db: db)
        let sameKey = oldParent == parentWord && oldChild == childWord
        let newKeyVacant = try logicalRelatedCount(parentWord: parentWord, childWord: childWord, db: db) == 0
        if sameKey || newKeyVacant {
            try db.execute(sql: """
                UPDATE related
                SET pword = ?, cword = ?
                WHERE pword = ? AND cword = ? AND cword IS NOT NULL
                """, arguments: [parentWord, childWord, oldParent, oldChild])
        } else {
            let uses = try Int.fetchOne(db, sql: "SELECT max(score) FROM related WHERE pword = ? AND cword = ?", arguments: [oldParent, oldChild])
            try db.execute(sql: "DELETE FROM related WHERE pword = ? AND cword = ? AND cword IS NOT NULL",
                           arguments: [oldParent, oldChild])
            try db.execute(sql: """
                UPDATE related
                SET score = max(coalesce(score, 0), coalesce(?, 0))
                WHERE pword = ? AND cword = ? AND cword IS NOT NULL
                """, arguments: [uses, parentWord, childWord])
        }
        let affected = max(oldCount, db.changesCount)
        let revision = try bumpTableRevision("related", db: db)
        if !sameKey {
            try writeRowFence(table: "related", k1: oldParent, k2: oldChild,
                              action: .delete, revision: revision, db: db)
        }
        try writeRowFence(table: "related", k1: parentWord, k2: childWord,
                          action: .upsert, revision: revision, db: db)
        return EditorMutationResult(rowID: id, affectedRows: affected)
    }

    private func deleteRelated(id: Int64, old: Related?, db: Database) throws -> EditorMutationResult {
        let (oldParent, oldChild) = try wordsOfRelated(id: id, old: old, db: db)
        try db.execute(sql: "DELETE FROM related WHERE pword = ? AND cword = ? AND cword IS NOT NULL",
                       arguments: [oldParent, oldChild])
        let affected = db.changesCount
        let revision = try bumpTableRevision("related", db: db)
        try writeRowFence(table: "related", k1: oldParent, k2: oldChild,
                          action: .delete, revision: revision, db: db)
        return EditorMutationResult(rowID: nil, affectedRows: affected)
    }

    private func clearEditorTable(_ table: String, db: Database) throws -> EditorMutationResult {
        guard isValidTableName(table), table != "im", table != "keyboard" else {
            throw LimeDBError.invalidTableName(table)
        }
        try db.execute(sql: "DELETE FROM \(table)")
        let affected = db.changesCount
        let revision = try bumpTableRevision(table, db: db)
        try writeTableFence(table: table, action: .clear, revision: revision, db: db)
        try deleteSupersededRowFences(table: table, revision: revision, db: db)
        return EditorMutationResult(rowID: nil, affectedRows: affected)
    }

    private func replaceTableFromPayload(table: String,
                                         payload: StagedTablePayload,
                                         preserveLearning: Bool,
                                         db: Database) throws {
        guard isValidMappingEditorTable(table) else { throw LimeDBError.invalidTableName(table) }
        try ensureMappingTable(table, db: db)
        let ofUser = try rowsOfUser(table, payload, preserveLearning: preserveLearning, db: db)
        try db.execute(sql: "DELETE FROM \(table)")
        for row in payload.rows + ofUser.rows {
            if table == "phonetic" {
                try db.execute(sql: """
                    INSERT INTO \(table) (code, word, score, basescore, code3r)
                    VALUES (?, ?, ?, ?, ?)
                    """, arguments: [row.code, row.word, row.score, row.baseScore, LimeDB.tonelessCode(row.code)])
            } else {
                try db.execute(sql: """
                    INSERT INTO \(table) (code, word, score, basescore)
                    VALUES (?, ?, ?, ?)
                    """, arguments: [row.code, row.word, row.score, row.baseScore])
            }
        }
        try FirstStart.runAgain(in: db)
        try db.execute(sql: "DELETE FROM im WHERE code = ?", arguments: [table])
        for row in payload.imRows {
            try db.execute(sql: """
                INSERT INTO im (code, title, desc, keyboard, disable, selkey, endkey, spacestyle)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                """, arguments: [
                    table,
                    row.title,
                    row.desc,
                    row.keyboard,
                    row.disable,
                    row.selkey,
                    row.endkey,
                    row.spacestyle,
                ])
        }
        if payload.imRows.isEmpty {
            try db.execute(sql: """
                INSERT INTO im (code, title, desc)
                VALUES (?, 'name', ?)
                """, arguments: [table, defaultImFullName(table, fallback: table)])
        }
        try ofUser.putInfoBack(db)
        let revision = try bumpTableRevision(table, db: db)
        try writeLifecycleIntent(table: table, revision: revision,
                                 action: .install, preserveLearning: preserveLearning, db: db)
        try writeTableFence(table: table, action: .replace, revision: revision, db: db)
        try deleteSupersededRowFences(table: table, revision: revision, db: db)
    }

    /// What stays when a common table of DIME and LIME comes over an installed one
    private struct OfUser {
        var rows: [StagedMappingRow] = []
        /// In `im`: the layout, the end key, and the switch of the input method, and also the name if it is not one of a supplied table
        var info: [Row] = []
        var isOff = false
        var table = ""

        func putInfoBack(_ db: Database) throws {
            for row in info {
                try db.execute(sql: "DELETE FROM im WHERE code = ? AND title = ?", arguments: [table, row["title"] as String])
                try db.execute(sql: "INSERT INTO im (code, title, desc, keyboard, disable, selkey, endkey, spacestyle) VALUES (?, ?, ?, ?, ?, ?, ?, ?)", arguments: [
                    table, row["title"] as String, row["desc"] as String?, row["keyboard"] as String?, 0,
                    row["selkey"] as String? ?? "", row["endkey"] as String? ?? "", row["spacestyle"] as String? ?? "",
                ])
            }
            if isOff { try db.execute(sql: "UPDATE im SET disable = 1 WHERE code = ?", arguments: [table]) }
        }
    }

    private static let suppliedNames = ["cj": ["倉頡輸入法"], "phonetic": ["注音輸入法"], "array": ["行列輸入法", "行列30"]]

    /// A row of the user is neither in the new table nor in an earlier supplied one, so also a row without a pick stays. A supplied row that the new table does not
    /// have stays only if the user picked it. The counts of all rows are in `ngram`, and nobody writes them a second time.
    private func rowsOfUser(_ table: String, _ payload: StagedTablePayload, preserveLearning: Bool, db: Database) throws -> OfUser {
        var found = OfUser()
        guard let old = payload.oldRows, try Int.fetchOne(db, sql: "SELECT 1 FROM \(table) LIMIT 1") != nil else { return found }
        found.table = table
        let new = Set(payload.rows.map { StagedTablePayload.key($0.code, $0.word) })
        let rows = try Row.fetchCursor(db, sql: """
            SELECT code, word, coalesce(score, 0), \(LimePicks.largest(table, row: "t", in: db)) > 0 FROM \(table) AS t WHERE code <> '' AND word <> '' ORDER BY _id
            """)
        while let row = try rows.next() {
            let code = row[0] as String, word = row[1] as String, key = StagedTablePayload.key(code, word)
            guard !new.contains(key), !old.contains(key) || preserveLearning && row[3] as Bool else { continue }
            found.rows.append(StagedMappingRow(code: code, word: word, score: preserveLearning ? row[2] as Int : 0, baseScore: 0))
        }
        found.info = try Row.fetchAll(db, sql: """
            SELECT title, desc, keyboard, selkey, endkey, spacestyle FROM im WHERE code = ? AND title IN ('keyboard', 'limeendkey', 'name', 'disable') ORDER BY _id
            """, arguments: [table]).filter {
            guard $0["title"] as String? == "name" else { return true }
            let name = $0["desc"] as String? ?? ""
            return !name.isEmpty && Self.suppliedNames[table]?.contains(name) != true
        }
        found.isOff = try Row.fetchAll(db, sql: "SELECT disable FROM im WHERE code = ?", arguments: [table]).contains { Self.parseBoolFlag($0[0]) }
        return found
    }

    func hasPhrases(_ table: String, moreThan count: Int) -> Bool {
        guard isValidTableName(table), !checkDBConnection() else { return false }
        return (try? dbQueue.read {
            try Int.fetchOne($0, sql: "SELECT count(*) FROM (SELECT 1 FROM \(table) WHERE length(word) > 1 LIMIT ?)", arguments: [count + 1])
        }) ?? 0 > count
    }

    /// Every released table of 注音 names the layout of 標準, and so does each text import. The keys must show what
    /// the type of the user reads. Another layout in the file is there on purpose and stays.
    private func fitPhoneticLayout(to type: String, db: Database) throws {
        // The same order as in getAllImConfigs: another row counts only without a row of the keyboard.
        let layout = try String.fetchOne(db, sql: """
            SELECT keyboard FROM im WHERE code = 'phonetic' AND IFNULL(keyboard, '') <> ''
            ORDER BY title = 'keyboard' DESC, _id LIMIT 1
            """)
        guard layout == nil || layout == "phonetic" || layout == "lime_phonetic" else { return }
        let fitting = LimeDB.phoneticLayout(ofType: type)
        guard fitting != layout else { return }
        try db.execute(sql: "DELETE FROM im WHERE code = 'phonetic' AND title = 'keyboard'")
        try db.execute(sql: """
            INSERT INTO im (code, title, desc, keyboard)
            VALUES ('phonetic', 'keyboard', IFNULL((SELECT desc FROM keyboard WHERE code = ?), ?), ?)
            """, arguments: [fitting, fitting, fitting])
    }

    /// After the restore of an iPhone backup. LIME 6.1.38 saved the type that the user had picked with an older layout,
    /// mostly the one of 標準. Another layout stays.
    func fitRestoredPhoneticLayout(to type: String) throws {
        guard !checkDBConnection() else { throw DBServerError.datasourceUnavailable }
        try dbQueue.write { db in
            let layout = try String.fetchOne(db, sql: """
                SELECT keyboard FROM im WHERE code = 'phonetic' AND title = 'keyboard' ORDER BY _id LIMIT 1
                """)
            guard layout == "phonetic" || layout == "lime_phonetic" else { return }
            try fitPhoneticLayout(to: type, db: db)
        }
    }

    /// The layout that a type of 注音 gets. The same as resolvePhoneticKeyboardCode on Android.
    /// LIME until 6.1.38 also stored the codes of layouts as the type.
    static func phoneticLayout(ofType type: String) -> String {
        switch type {
        case "et_41", "eten", "phoneticet41": return "phoneticet41"
        case "eten26", "hsu": return "limenum"
        case "eten26_symbol", "et26": return "et26"
        case "hsu_symbol": return "hsu"
        default: return "phonetic"
        }
    }

    /// The type for an imported layout with the symbols of 倚天 or 許氏: LIME must read the keys as they show.
    static func phoneticType(_ present: String, forImportedLayout layout: String?) -> String {
        switch layout {
        case "phoneticet41": return ["et_41", "eten", "phoneticet41"].contains(present) ? present : "et_41"
        case "et26": return ["eten26", "eten26_symbol", "et26"].contains(present) ? present : "eten26_symbol"
        case "hsu": return ["hsu", "hsu_symbol"].contains(present) ? present : "hsu_symbol"
        default: return present
        }
    }

    private func deleteLifecycleTable(table: String,
                                      preserveLearning: Bool,
                                      db: Database) throws {
        guard isValidMappingEditorTable(table) else { throw LimeDBError.invalidTableName(table) }
        try db.execute(sql: "DELETE FROM \(table)")
        try db.execute(sql: "DELETE FROM im WHERE code = ?", arguments: [table])
        let revision = try bumpTableRevision(table, db: db)
        try writeLifecycleIntent(table: table, revision: revision,
                                 action: .delete, preserveLearning: preserveLearning, db: db)
        try writeTableFence(table: table, action: .clear, revision: revision, db: db)
        try deleteSupersededRowFences(table: table, revision: revision, db: db)
    }

    private func readStagedTablePayload(_ url: URL,
                                        table: String,
                                        sourceTable explicitSourceTable: String?) throws -> StagedTablePayload {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw DBServerError.fileNotFound(url.path)
        }
        guard isValidTableName(table) else {
            throw LimeDBError.invalidTableName(table)
        }
        var config = Configuration()
        config.readonly = true
        let sourceQueue = try DatabaseQueue(path: url.path, configuration: config)
        defer { closeQueue(sourceQueue, label: url.path) }
        return try sourceQueue.read { db in
            let sourceTable: String
            if let explicitSourceTable {
                guard isValidTableName(explicitSourceTable) else {
                    throw LimeDBError.invalidTableName(explicitSourceTable)
                }
                guard try db.tableExists(explicitSourceTable) else {
                    throw DBServerError.invalidStagingDatabase(table)
                }
                sourceTable = explicitSourceTable
            } else if try db.tableExists("custom") {
                sourceTable = "custom"
            } else if try db.tableExists(table) {
                sourceTable = table
            } else {
                throw DBServerError.invalidStagingDatabase(table)
            }
            let columns = try Row.fetchAll(db, sql: "PRAGMA table_info(\(sourceTable))")
                .compactMap { $0["name"] as String? }
            guard columns.contains("code"), columns.contains("word") else {
                throw DBServerError.invalidStagingDatabase(table)
            }
            let scoreExpr = columns.contains("score") ? "COALESCE(score, 0)" : "0"
            let baseScoreExpr = columns.contains("basescore") ? "COALESCE(basescore, 0)" : "0"
            let rows = try Row.fetchAll(db, sql: """
                SELECT code, word, \(scoreExpr) AS score, \(baseScoreExpr) AS basescore
                FROM \(sourceTable)
                WHERE code IS NOT NULL AND code <> ''
                  AND word IS NOT NULL AND word <> ''
                """).map {
                StagedMappingRow(code: $0["code"] as String? ?? "",
                                 word: $0["word"] as String? ?? "",
                                 score: $0["score"] as Int? ?? 0,
                                 baseScore: $0["basescore"] as Int? ?? 0)
            }
            guard !rows.isEmpty else { throw DBServerError.invalidStagingDatabase(table) }

            let imRows: [StagedIMRow]
            if try db.tableExists("im") {
                let metadataRows: [Row]
                if explicitSourceTable != nil {
                    metadataRows = try Row.fetchAll(db, sql: """
                        SELECT title, desc, keyboard, disable, selkey, endkey, spacestyle
                        FROM im
                        WHERE code = ?
                        """, arguments: [sourceTable])
                } else {
                    metadataRows = try Row.fetchAll(db, sql: """
                        SELECT title, desc, keyboard, disable, selkey, endkey, spacestyle
                        FROM im
                        WHERE code = ? OR code = 'custom'
                        """, arguments: [table])
                }
                imRows = metadataRows.map {
                    StagedIMRow(title: $0["title"] as String?,
                                desc: $0["desc"] as String?,
                                keyboard: $0["keyboard"] as String?,
                                // Tables from an older Android LIME hold TEXT here, see parseBoolFlag.
                                disable: Self.parseBoolFlag($0["disable"]) ? 1 : 0,
                                selkey: $0["selkey"] as String? ?? "",
                                endkey: $0["endkey"] as String? ?? "",
                                spacestyle: $0["spacestyle"] as String? ?? "")
                }
            } else {
                imRows = []
            }
            var oldRows: Set<String>?
            if explicitSourceTable == nil, try db.tableExists("old_rows") {
                oldRows = try Set(Row.fetchCursor(db, sql: "SELECT code, word FROM old_rows").map { StagedTablePayload.key($0[0] as String, $0[1] as String) })
            }
            return StagedTablePayload(rows: rows, imRows: imRows, oldRows: oldRows)
        }
    }

    private func validateMappingKey(table: String, code: String, word: String) throws {
        guard isValidMappingEditorTable(table) else { throw LimeDBError.invalidTableName(table) }
        guard !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !word.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DBServerError.invalidEditorMutation("empty mapping key")
        }
    }

    private func validateRelatedKey(parentWord: String, childWord: String) throws {
        guard !parentWord.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !childWord.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DBServerError.invalidEditorMutation("empty related key")
        }
    }

    private func isValidMappingEditorTable(_ table: String) -> Bool {
        isValidTableName(table) && table != "related" && table != "im" && table != "keyboard"
    }

    private func logicalMappingCount(table: String, code: String, word: String, db: Database) throws -> Int {
        try Int.fetchOne(db,
                         sql: "SELECT COUNT(*) FROM \(table) WHERE code = ? AND word = ? AND word IS NOT NULL",
                         arguments: [code, word]) ?? 0
    }

    private func logicalRelatedCount(parentWord: String, childWord: String, db: Database) throws -> Int {
        try Int.fetchOne(db,
                         sql: "SELECT COUNT(*) FROM related WHERE pword = ? AND cword = ? AND cword IS NOT NULL",
                         arguments: [parentWord, childWord]) ?? 0
    }

    private func ensureColdIntentTables(_ db: Database) throws {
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

    private func bumpTableRevision(_ table: String, db: Database) throws -> Int {
        let key = "rev:\(table)"
        let raw = try String.fetchOne(db, sql: "SELECT value FROM sync_meta WHERE key = ?",
                                      arguments: [key])
        let next = (raw.flatMap(Int.init) ?? 0) + 1
        try db.execute(sql: """
            INSERT INTO sync_meta(key, value) VALUES (?, ?)
            ON CONFLICT(key) DO UPDATE SET value = excluded.value
            """, arguments: [key, String(next)])
        return next
    }

    private func writeRowFence(table: String, k1: String, k2: String,
                               action: EditorFenceAction, revision: Int,
                               db: Database) throws {
        try db.execute(sql: """
            INSERT INTO editor_fence(tbl, k1, k2, action, revision)
            VALUES (?, ?, ?, ?, ?)
            ON CONFLICT(tbl, k1, k2) DO UPDATE SET
                action = excluded.action,
                revision = excluded.revision
            """, arguments: [table, k1, k2, action.rawValue, revision])
    }

    private func writeTableFence(table: String, action: EditorTableFenceAction,
                                 revision: Int, db: Database) throws {
        try db.execute(sql: """
            INSERT INTO editor_table_fence(tbl, action, revision)
            VALUES (?, ?, ?)
            ON CONFLICT(tbl) DO UPDATE SET
                action = excluded.action,
                revision = excluded.revision
            """, arguments: [table, action.rawValue, revision])
    }

    private func writeLifecycleIntent(table: String, revision: Int,
                                      action: IMTableLifecycleAction,
                                      preserveLearning: Bool,
                                      db: Database) throws {
        try db.execute(sql: """
            INSERT INTO im_lifecycle_intent(tbl, revision, action, preserve_learning)
            VALUES (?, ?, ?, ?)
            """, arguments: [table, revision, action.rawValue, preserveLearning ? 1 : 0])
    }

    private func deleteSupersededRowFences(table: String, revision: Int, db: Database) throws {
        try db.execute(sql: "DELETE FROM editor_fence WHERE tbl = ? AND revision <= ?",
                       arguments: [table, revision])
    }

    private func revisionMap(_ db: Database) throws -> [String: Int] {
        let hasMeta = try (Int.fetchOne(db,
                                        sql: "SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name = 'sync_meta'") ?? 0) > 0
        guard hasMeta else { return [:] }
        let rows = try Row.fetchAll(db, sql: "SELECT key, value FROM sync_meta WHERE key LIKE 'rev:%'")
        var result: [String: Int] = [:]
        for row in rows {
            guard let key = row["key"] as String?,
                  let value = row["value"] as String?,
                  let revision = Int(value) else { continue }
            result[String(key.dropFirst(4))] = revision
        }
        return result
    }

    private func closeQueue(_ queue: DatabaseQueue, label: String) {
        do {
            try queue.close()
        } catch {
            NSLog("LimeDB close failed for \(label): \(error)")
        }
    }

    // MARK: - The search of LIME 7

    /// The search of lime-core, for each input method.
    /// - Parameters:
    ///   - build: the setting 智慧組詞
    ///   - turn: from `newLdSearch`
    ///   - most: the number of results, 0 for all
    /// - Returns: the results without the typed code. Nil: there is none, or the database is not ready. Empty: a newer key is there, or the input
    ///   ended, so nobody needs a list.
    func searchLd(_ typed: String, build: Bool, turn: Int, most: Int = 0) -> [Mapping]? {
        let found = resultsOfLimeCore(typed, build: build, turn: turn, most: most)
        guard found?.isEmpty != true, let mark = fullWidthMark(typed) else { return found }
        var list = found ?? []
        if !list.contains(where: { $0.word == mark.word }) { list.insert(mark, at: min(3, list.count)) }
        return list
    }

    /// ， or 。 for its key alone, if this key is no other key of the layout.
    private func fullWidthMark(_ typed: String) -> Mapping? {
        guard typed.count == 1, let word = [",": "，", "<": "，", ".": "。", ">": "。"][preProcessingRemappingCode(typed)] else { return nil }
        return Mapping(id: 0, code: typed, word: word, score: 0, baseScore: 0, recordType: Mapping.RecordType.chinesePunctuation)
    }

    private func resultsOfLimeCore(_ typed: String, build: Bool, turn: Int, most: Int) -> [Mapping]? {
        let table = currentTableName
        guard learnsWithLimeCore, isValidTableName(table), !Thread.isMainThread else { return nil }
        let isPhonetic = table == "phonetic"
        let options = LdSearch.Options(table: table, keyboard: keyboard(of: table), build: build, sort: sortSuggestions, unfinished: similarCodeCandidatesCap > 0)
        // With no similar codes, LIME picks the longest start from the complete list of rows.
        let wanted = !build && similarCodeCandidatesCap <= 0 ? 0 : most
        // Without 智慧組詞, LIME 6 searched 注音 without the spaces that say nothing.
        let places = !build && isPhonetic && !LimeDB.isDualCodeKeyboard(phoneticKeyboardType) ? placesWithoutPickingSpace(typed) : nil
        let keys = places.map { places in String(places.map { Array(typed)[$0] }) } ?? typed
        guard let list = ldSearch.search(keys, options, turn: turn, most: wanted) else { return nil }
        guard !list.isEmpty else { return [] }

        lastCode = typed
        // A key of 許氏 and 倚天 26 keys has two meanings. The user sees the reading of one result.
        let read = Self.shownReading(list.lazy.map { (code: $0.code, keys: $0.keys, flags: $0.flags) })
        lastReading = LimeDB.isDualCodeKeyboard(phoneticKeyboardType) && isPhonetic
            ? read.map { $0.code + preProcessingRemappingCode(String(typed.dropFirst($0.keys))) } : nil
        let results = list.map {
            let isFinished = $0.flags & LimeLd.unfinished == 0
            var result = Mapping(id: 0, code: $0.code, word: $0.text, score: 0, baseScore: 0,
                                 recordType: isFinished && $0.keys == keys.count ? Mapping.RecordType.exactMatchToCode
                                     : Mapping.RecordType.partialMatchToCode,
                                 codeorig: typed)
            result.found = $0
            // One key of 快拼 is no reading. The learning then takes the first row of each character.
            result.readings = Self.readings($0.text, code: $0.code, cuts: $0.flags & LimeLd.shortCode == 0 ? $0.cuts : [],
                                            isPhonetic: isPhonetic, isFinished: isFinished)
            return result
        }
        guard !build else { return results }
        var listed = listedWithoutPhrases(results, keys, table)
        if let places {
            // A pick takes the typed keys up to its last one.
            for index in listed.indices {
                if let found = listed[index].found, found.keys > 0 { listed[index].found = found.taking(places[min(found.keys, places.count) - 1] + 1) }
            }
        }
        return listed.isEmpty ? nil : listed
    }

    /// Without 智慧組詞, lime-core gives rows of the table, and LIME lists them as LIME 6 did.
    private func listedWithoutPhrases(_ results: [Mapping], _ typed: String, _ table: String) -> [Mapping] {
        let keyboard = keyboard(of: table)
        let front = similarCodeCandidatesCap > 0 && table == "phonetic" && keyboard != .hsu && keyboard != .eten26
            ? Self.firstSyllableLength(preProcessingRemappingCode(typed)) : 0
        var similarShown = 0
        // No word of white space, and in 行列 no word that is the name of its key.
        let rows = results.filter {
            !$0.word.allSatisfy(\.isWhitespace) && !(table == "array" && $0.code.count == 1 && $0.word == keyToKeyName($0.code, table, false))
        }
        // With no similar codes and no row of the typed code, LIME 6 showed the rows of the longest start that has rows.
        let start = rows.map { $0.found?.keys ?? 0 }.max() ?? 0
        return rows.filter {
            // The characters of the first syllable of 注音 do not count, as in LIME 6.
            let isFront = front > 0 && $0.found?.keys == front && front < typed.count && $0.word.count == 1
            guard $0.isPartialMatchToCodeRecord, !isFront else { return true }
            if similarCodeCandidatesCap <= 0 { return start < typed.count && $0.found?.keys == start }
            similarShown += 1
            return similarShown <= similarCodeCandidatesCap
        }
    }

    /// The places of the typed keys without the spaces that say nothing, or nil if each key says something. As LIME 6:
    /// a space after a tone says nothing. After other keys it is the first tone if the table has such a reading and every
    /// earlier syllable has a tone or a space. Otherwise it only starts a pick. 5 ul4 is 只要, so that space stays.
    private func placesWithoutPickingSpace(_ typed: String) -> [Int]? {
        let standard = Array(preProcessingRemappingCode(typed).lowercased())
        guard standard.contains(" "), standard.count == typed.count else { return nil }
        let tones: Set<Character> = ["3", "4", "6", "7", " "]
        var places: [Int] = [], tonesTyped = true, at = 0
        while at < standard.count {
            let size = Self.firstSyllableLength(String(standard[at...]))
            if size == 0 {
                if standard[at] != " " || places.isEmpty { places.append(at) }
                at += 1
                continue
            }
            let syllable = String(standard[at..<at + size])
            if !syllable.hasSuffix(" ") {
                tonesTyped = tonesTyped && size > 1 && tones.contains(standard[at + size - 1])
                places += at..<at + size
                at += size
                continue
            }
            let keys = String(syllable.dropLast()), next = String(standard[(at + size)...].drop { $0 == " " })
            var joined = String((keys + next).prefix(Self.firstSyllableLength(keys + next)))
            while let last = joined.last, tones.contains(last) { joined.removeLast() }
            var firstTone = joined.count > keys.count
            if !firstTone, tonesTyped {
                if places.isEmpty {
                    firstTone = hasRow("SELECT 1 FROM phonetic WHERE code=? AND length(word)=1", [keys])
                } else {
                    firstTone = hasPhrase(String(places.map { standard[$0] }) + syllable, moreMayFollow: !next.isEmpty)
                }
            }
            places += at..<at + (firstTone ? size : size - 1)
            at += size
        }
        return places.count == standard.count ? nil : places
    }

    private func hasRow(_ sql: String, _ arguments: [String]) -> Bool {
        (try? dbQueue.read { try Row.fetchOne($0, sql: sql, arguments: StatementArguments(arguments)) }) != nil
    }

    /// As `tonedPhrases` of LIME 6: is there a phrase for these keys that can use the tone at their end?
    private func hasPhrase(_ typed: String, moreMayFollow: Bool) -> Bool {
        var conditions = "", readings: [String] = [], codes: [String] = [], all = "", rest = Substring(typed)
        while !rest.isEmpty {
            let syllable = String(rest.prefix(Self.firstSyllableLength(String(rest))))
            guard let tone = syllable.last else { return false }
            rest = rest.dropFirst(syllable.count)
            let toned = syllable.count > 1 && "3467 ".contains(tone)
            let keys = toned ? String(syllable.dropLast()) : syllable
            all += keys
            codes.append(all)
            guard toned else { continue }
            let anyTone = tone == "7" && codes.count > 1
            conditions += " AND (length(word)<\(codes.count) OR substr(word,\(codes.count),1) IN"
                + " (SELECT word FROM phonetic WHERE \(anyTone ? "code3r" : "code")=?))"
            readings.append(anyTone ? keys : syllable.trimmingCharacters(in: .whitespaces))
        }
        let count = codes.count
        guard count > 1, !readings.isEmpty, let last = all.unicodeScalars.last,
              let following = Unicode.Scalar(last.value + 1) else { return false }
        var clause = "(code3r>=? AND code3r<? AND length(word)>=\(count))"
        var arguments = [all, String(all.dropLast()) + String(Character(following))]
        for length in 2..<max(2, count) {
            clause += " OR (code3r=? AND length(word)=\(length))"
            arguments.append(codes[length - 1])
        }
        let sql = "SELECT length(word) FROM phonetic WHERE (\(clause))\(conditions) ORDER BY length(word)>\(count),"
            + " min(length(code3r),\(all.count)) DESC, code3r=? DESC, _id LIMIT 1"
        let found = try? dbQueue.read { try Int.fetchOne($0, sql: sql, arguments: StatementArguments(arguments + readings + [all])) }
        guard let length = found ?? nil else { return false }
        return moreMayFollow || length == count
    }

    /// The number of standard 注音 keys of the first syllable, with its tone: su3cl3 gives 3, sucl3 gives 2.
    private static func firstSyllableLength(_ keys: String) -> Int {
        var rest = Substring(keys), length = 0
        for part in ["1qaz2wsxedcrfv5tgbyhn", "ujm", "8ik,9ol.0p;/-"] where rest.first.map({ part.contains($0) }) == true {
            rest = rest.dropFirst()
            length += 1
        }
        if length > 0, rest.first.map({ "3467 ".contains($0) }) == true { length += 1 }
        return length
    }

    private func keyboard(of table: String) -> LimeLd.Keyboard {
        switch table {
        case "phonetic":
            switch phoneticKeyboardType {
            case "et_41", "eten": return .eten
            case let type where type.hasPrefix("eten26") || type == "et26": return .eten26
            case let type where type.hasPrefix("hsu"): return .hsu
            default: return .standard
            }
        case "dayi", "ez": return .standard
        case "array": return .symbols
        default: return .plain
        }
    }

    /// These typed keys are a code of the present table, or a longer code begins with them.
    func beginsCode(_ typed: String) -> Bool {
        let table = currentTableName, keys = preProcessingRemappingCode(typed).lowercased()
        guard let last = keys.unicodeScalars.last, let after = Unicode.Scalar(last.value + 1), isValidTableName(table) else { return false }
        let next = String(String.UnicodeScalarView(keys.unicodeScalars.dropLast())) + String(after)
        return (try? dbQueue.read { try Bool.fetchOne($0, sql: "SELECT EXISTS(SELECT 1 FROM \(table) WHERE code>=? AND code<?)", arguments: [keys, next]) }) ?? true
    }

    /// The first result that can give the reading on the screen. A prediction has keys that the user did not type yet, so it gives none.
    static func shownReading<S: Sequence>(_ results: S) -> (code: String, keys: Int)? where S.Element == (code: String, keys: Int, flags: Int) {
        results.first { $0.flags & LimeLd.unfinished == 0 || $0.code.count <= $0.keys }.map { ($0.code, $0.keys) }
    }

    /// The keys of each character of a result of lime-core. The tones of 注音 are no part of the code of a phrase. `isFinished` is false for a
    /// result with an unfinished code. Without tones, such a code can still be complete: then the cuts take all of it. A prediction has
    /// more code than the user typed, so its last character has no reading.
    private static func readings(_ word: String, code: String, cuts: [Int], isPhonetic: Bool, isFinished: Bool) -> [String] {
        var readings = [String](repeating: "", count: word.count)
        let parts = word.count == 1 ? [code.count] : cuts
        guard parts.count == word.count, parts.reduce(0, +) <= code.count else { return readings }
        let isComplete = isFinished || !isPhonetic && parts.reduce(0, +) == code.count
        var rest = Substring(code)
        for (i, size) in parts.enumerated() {
            if isComplete || i < parts.count - 1 { readings[i] = rest.prefix(size).filter { !isPhonetic || !"3467 ".contains($0) } }
            rest = rest.dropFirst(size)
        }
        return readings
    }

    var _ldWaitingForTesting: Int { ldSearch._waitingForTesting }
    var _hasLdSessionForTesting: Bool { ldSearch._hasSessionForTesting }
    var _hasLdQuickForTesting: Bool { ldSearch.hasQuick }

    /// The words after a commit, of the language model and of the user. The table `related` gives only the pairs of the user.
    /// - Parameters:
    ///   - before: the original text before the cursor. It ends with `word`. See `NextWords.textBefore`.
    ///   - word: the last commit
    /// - Returns: nil means: use `getRelatedMappings`.
    func nextWords(after before: String, word: String, limit: Int) -> [Mapping]? {
        guard Self.givesNextWords, !Thread.isMainThread else { return nil }
        return ldSearch.nextWords(after: before, word: word, limit: limit)?.map {
            var found = Mapping(id: 0, code: "", word: $0.text, score: 0, baseScore: 0, recordType: Mapping.RecordType.relatedPhrase,
                                pword: NextWords.end(before, $0.before))
            found.isOfUser = $0.kind & LimeNext.ofUser != 0
            found.isEnding = $0.kind & LimeNext.completion != 0 && $0.kind & LimeNext.following == 0
            return found
        }
    }

    // MARK: - × and 記住新詞

    /// ×: the user removes a phrase or a related word, also a supplied one. It returns false if nothing changed. Not on the main thread.
    func removeLearned(_ candidate: Mapping) -> Bool {
        guard learnsWithLimeCore, canRemove(candidate) else { return false }
        let table = currentTableName
        return ldSearch.decide {
            if let first = candidate.pword {
                try LimePairs.remove(first, candidate.word, byKeyboard: true, in: $0)
            } else {
                try LimePhrases.block(candidate.word, table: table, in: $0)
            }
        }
    }

    /// Only what the user taught can be removed: a phrase that the user learned or added, or such a pair. A supplied phrase or pair stays,
    /// also a much used one, and a phrase that LIME only joins now is not the user's. For a pair, `canRemove` also asks the model.
    /// See docs/CANDIDATE_REMOVE_EDIT.md.
    static func isRemovable(_ candidate: Mapping) -> Bool {
        if candidate.isRelatedPhraseRecord { return candidate.isOfUser && candidate.pword?.isEmpty == false }
        guard let found = candidate.found, 2...8 ~= candidate.word.unicodeScalars.count, LimePhrases.hasChinese(candidate.word) else { return false }
        return found.sources & LimeLd.learned != 0 && found.sources & LimeLd.supplied == 0
    }

    /// The complete rule. Not on the main thread.
    func canRemove(_ candidate: Mapping) -> Bool {
        guard Self.isRemovable(candidate) else { return false }
        guard candidate.isRelatedPhraseRecord, let first = candidate.pword else { return true }
        return !isModelPair(first, candidate.word)
    }

    /// The language model has this pair. lime-core marks a supplied pair that the user picked like a learned one, so LIME reads the model
    /// row. A source bit of lime-core for the next words should replace this.
    private func isModelPair(_ first: String, _ second: String) -> Bool {
        guard !checkDBConnection() else { return true }
        return (try? dbQueue.read {
            try Bool.fetchOne($0, sql: "SELECT EXISTS(SELECT 1 FROM ngram WHERE context=? AND word=? AND basescore IS NOT NULL)",
                              arguments: [first, second])
        }) ?? true
    }

    /// 記住新詞: the phrase is stronger than a learned one, and a removed phrase comes back. Not on the main thread.
    func remember(_ units: [LimePhrases.Unit]) -> Bool {
        guard learnsWithLimeCore else { return false }
        let table = currentTableName
        return ldSearch.decide { try LimePhrases.add(units, table: table, in: $0) }
    }

    /// The characters of a candidate with the keys that the user typed for each one, "" if they are not known
    static func typedUnits(_ candidate: Mapping) -> [LimePhrases.Unit] {
        let characters = candidate.word.unicodeScalars.map(String.init)
        let code = candidate.code, cuts = characters.count == 1 ? [code.count] : candidate.found?.cuts ?? []
        guard cuts.count == characters.count, cuts.reduce(0, +) <= code.count, (candidate.found?.flags ?? 0) & LimeLd.shortCode == 0 else {
            return characters.map { LimePhrases.Unit(key: "", character: $0) }
        }
        // The last cut of a prediction has only the typed keys, and the code goes on.
        let isCut = (candidate.found?.flags ?? 0) & LimeLd.unfinished != 0 && cuts.reduce(0, +) < code.count
        var rest = Substring(code)
        return zip(characters, cuts).enumerated().map { i, one in
            defer { rest = rest.dropFirst(one.1) }
            let key = isCut && i == characters.count - 1 ? "" : rest.prefix(one.1).trimmingCharacters(in: .whitespaces)
            return LimePhrases.Unit(key: key, character: one.0)
        }
    }

    /// The complete codes of the present table. Keys without a tone and unknown keys get the code that fits, the most used one first. A character without
    /// a code keeps the key "".
    func completeUnits(_ units: [LimePhrases.Unit]) -> [LimePhrases.Unit] {
        let table = currentTableName
        guard isValidTableName(table), !checkDBConnection() else { return units }
        return units.map { unit in
            let code = try? dbQueue.read {
                try String.fetchOne($0, sql: """
                    SELECT code FROM \(table) AS t WHERE word=? AND ifnull(code,'')<>'' AND instr(code,' ')=0
                    ORDER BY code=? DESC, substr(code,1,length(?))=? DESC, \(LimePicks.number(table, row: "t", in: $0)) DESC, basescore DESC, _id LIMIT 1
                    """, arguments: [unit.character, unit.key, unit.key, unit.key])
            }
            return LimePhrases.Unit(key: code ?? "", character: unit.character)
        }
    }

    /// The other characters with the same keys, for the correction in 記住新詞
    func charactersLike(_ unit: LimePhrases.Unit) -> [LimePhrases.Unit] {
        let table = currentTableName, isPhonetic = table == "phonetic"
        guard isValidTableName(table), !checkDBConnection(), !unit.key.isEmpty else { return [unit] }
        let plain = unit.key.filter { !"3467".contains($0) }
        // The right tone first, then the other tones
        let rows = (try? dbQueue.read {
            try Row.fetchAll($0, sql: """
                SELECT word, code FROM \(table) AS t WHERE \(isPhonetic ? "code3r" : "code")=? AND length(word)=1
                ORDER BY code=? DESC, \(LimePicks.number(table, row: "t", in: $0)) DESC, basescore DESC, _id LIMIT 60
                """, arguments: [isPhonetic ? plain : unit.key, unit.key]).map { ($0[0] as String? ?? "", $0[1] as String? ?? "") }
        }) ?? []
        var seen: Set<String> = [unit.character], list = [unit]
        for (word, code) in rows where seen.insert(word).inserted { list.append(LimePhrases.Unit(key: code, character: word)) }
        return list
    }

    // MARK: - 編輯字碼

    /// The language model has this phrase. lime-core asks the same for a model phrase: a row without a context and with a basescore.
    /// Not on the main thread.
    func isModelPhrase(_ word: String) -> Bool {
        guard !checkDBConnection() else { return false }
        return (try? dbQueue.read {
            try Bool.fetchOne($0, sql: "SELECT EXISTS(SELECT 1 FROM ngram WHERE context='' AND word=? AND basescore IS NOT NULL)",
                              arguments: [word])
        }) ?? false
    }

    /// The codes of this word in the present table, the most used one first. Not on the main thread.
    func codes(of word: String) -> [String] {
        var seen = Set<String>()
        return (getMappingByWord(word, table: currentTableName) ?? []).map(\.code).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// The keys of the present table. `key` is the character of the code in the table, `name` is its name, and `cap` is the key of the user's
    /// keyboard. 注音 keys follow the layout of the user. A key of 許氏 and 倚天 26 has two or three meanings, so the user chooses the symbol
    /// there, and `cap` is "".
    func codeKeys() -> [(key: String, name: String, cap: String)] {
        let table = currentTableName
        func pairs(_ keys: String, _ names: [String]) -> [(key: String, name: String, cap: String)] {
            let list = keys.map { String($0) }
            return zip(list, names.count == list.count ? names : list).map { (key: $0, name: $1, cap: $0) }
        }
        func named(_ keys: String, _ names: String) -> [(key: String, name: String, cap: String)] { pairs(keys, names.components(separatedBy: "|")) }
        /// The table has the standard keys for each layout, and Space for the first tone.
        func phonetic() -> [(key: String, name: String, cap: String)] {
            let layout = phoneticKeyboardType, symbols = named(LimeDB.BPMF_KEY, LimeDB.BPMF_CHAR)
            if LimeDB.isDualCodeKeyboard(layout) {
                return symbols.map { (key: $0.key, name: $0.name, cap: "") } + [(key: " ", name: "ˉ", cap: "")]
            }
            let space = [(key: " ", name: "ˉ", cap: "空白")]
            guard layout == "et_41" || layout == "eten" else { return symbols + space }
            // The first 41 keys of 倚天 need no Shift.
            let typed = Dictionary(zip(LimeDB.ETEN_KEY_REMAP.prefix(41), LimeDB.ETEN_KEY.prefix(41)).map { (String($0), String($1)) },
                                   uniquingKeysWith: { first, _ in first })
            return symbols.map { (key: $0.key, name: $0.name, cap: typed[$0.key] ?? $0.key) } + space
        }
        switch table {
        case "phonetic": return phonetic()
        case "cj", "cj4", "cj5", "scj", "ecj": return named(LimeDB.CJ_KEY, LimeDB.CJ_CHAR)
        case "dayi": return named(LimeDB.DAYI_KEY, LimeDB.DAYI_CHAR)
        case "array": return named(LimeDB.ARRAY_KEY, LimeDB.ARRAY_CHAR)
        case "array10": return pairs(LimeDB.ARRAY10_KEY, [])
        case "ez": return named(LimeDB.EZ_KEY, LimeDB.EZ_CHAR)
        default:
            let keys = getImConfig(table, "imkeys") ?? ""
            guard !keys.isEmpty else { return pairs("abcdefghijklmnopqrstuvwxyz0123456789,./;'", []) }
            return named(keys, getImConfig(table, "imkeynames") ?? "")
        }
    }

    /// Changes a row of the present table for the user: `old` nil adds one, and `new` nil removes one. The learned phrases stay as they are, and
    /// the picks of a changed row go with it. A new code also takes back a removal of the word. It returns false if the code did not change.
    /// Not on the main thread.
    /// - Parameter appDatabase: the file of the app, if this is the file of the keyboard. The change goes there first, so that the app and its
    ///   next publication have it.
    func changeCode(of word: String, from old: String?, to new: String?, appDatabase: URL? = nil) -> Bool {
        let table = currentTableName
        guard isValidTableName(table), !word.isEmpty, old != new, !checkDBConnection() else { return false }
        if let new {
            if new.trimmingCharacters(in: .whitespaces).isEmpty || codes(of: word).contains(new) { return false }
            guard takeBackRemoval(of: word, code: new) else { return false }
        }
        do {
            guard let appDatabase, appDatabase.path != dbPath() else {
                try editMapping(table, word, from: old, to: new)
                return true
            }
            try LimeDB(path: appDatabase.path).editMapping(table, word, from: old, to: new)
        } catch {
            NSLog("LimeDB: a code is not changed: %@", "\(error)")
            return false
        }
        // The file of the keyboard gets only the row. The numbers for the publication are those of the app's file.
        var values: [String: Any?] = [:]
        if let new {
            values = ["code": new, "word": word]
            if table == "phonetic" { values["code3r"] = LimeDB.tonelessCode(new) }
        }
        guard let old else {
            values["score"] = 0
            values["basescore"] = 0
            return addRecord(table, values) >= 0
        }
        guard new != nil else { return deleteRecord(table, "code = ? AND word = ?", [old, word]) >= 0 }
        return updateRecord(table, values, "code = ? AND word = ?", [old, word]) >= 0
    }

    /// A new or changed code is a clear wish to have the word, so it takes back a removal of the user, with the call of 記住新詞. Only that
    /// call does. False: the word stays removed.
    private func takeBackRemoval(of word: String, code: String) -> Bool {
        let isRemoved = (try? dbQueue.read {
            try Bool.fetchOne($0, sql: "SELECT EXISTS(SELECT 1 FROM ngram WHERE customorder=-2 AND substr(context,1,1)='@' AND word=?)",
                              arguments: [word])
        }) ?? false
        guard isRemoved else { return true }
        let own = code.filter { !$0.isWhitespace }
        let units = completeUnits(word.unicodeScalars.map { LimePhrases.Unit(key: "", character: String($0)) })
        // lime-core needs a key for each Chinese character. One without a code in this table gets the code of the word.
        return remember(units.map {
            $0.key.isEmpty && LimePhrases.hasChinese($0.character) ? LimePhrases.Unit(key: own, character: $0.character) : $0
        })
    }

    /// The same calls as the table editor of the app. A row that only the keyboard learned is not in the app's file.
    private func editMapping(_ table: String, _ word: String, from old: String?, to new: String?) throws {
        func has(_ code: String) -> Bool { countRecords(table, "code = ? AND word = ?", [code, word]) > 0 }
        let present = old.flatMap { has($0) ? LimeRecord(id: "0", code: $0, word: word) : nil }
        if let new, let present {
            _ = try performEditorMutation(.updateMapping(table: table, id: "0", old: present, code: new, word: word))
        } else if let new {
            if !has(new) { _ = try performEditorMutation(.addMapping(table: table, code: new, word: word)) }
        } else if let present {
            _ = try performEditorMutation(.deleteMapping(table: table, id: "0", old: present))
        }
    }

    /// The words after a commit come from the language model, and not from the supplied rows of `related`.
    static var givesNextWords: Bool { SuppliedDatabase.hasModel }

    /// See `LdSearch.newSearch`.
    func newLdSearch(_ keys: String) -> Int { learnsWithLimeCore ? ldSearch.newSearch(keys) : 0 }

    /// The input ended: a commit, a cancel, or the last Backspace. It never waits.
    func endLdInput(_ off: LimeLearn.Off) {
        if learnsWithLimeCore { ldSearch.endInput(off) }
    }

    /// See `LdSearch.commit`.
    func commitLd(_ picked: Mapping, isFirst: Bool, _ commitText: () -> Void) {
        if learnsWithLimeCore { ldSearch.commit(picked.word, picked.found, isFirst: isFirst, commitText) } else { commitText() }
    }

    /// See `LdSearch.learn`.
    func learnLdPhrases(_ phrases: [String], isPicked: Bool, _ off: LimeLearn.Off) {
        if learnsWithLimeCore { ldSearch.learn(phrases, isPicked: isPicked, off) }
    }

    /// See `LdSearch.countedInputs`.
    func countedLdInputs(taking: Bool) -> [String] { learnsWithLimeCore ? ldSearch.countedInputs(taking: taking) : [] }

    /// See `LdSearch.finishWriting`.
    func finishLdWriting() { if learnsWithLimeCore { ldSearch.finishWriting() } }

    /// Another database takes the place of this one.
    func forgetLdPhrases() { ldSearch.forgetPhrases() }

    /// See `LdSearch.whenWritten`.
    func whenLdWritten(within seconds: TimeInterval, _ done: @escaping () -> Void) {
        if learnsWithLimeCore { ldSearch.whenWritten(within: seconds, done) } else { done() }
    }

    /// The file is open again in `new`. See `LdSearch.hand`.
    func moveLdWords(to new: LimeDB) { ldSearch.hand(to: new.ldSearch) }

    private var learnsWithLimeCore: Bool { LimeCore.hasUsableSQLite }

    // MARK: - Mapping Queries

    /// Reverse lookup: find all mapping records for a given word.
    func getMappingByWord(_ keyword: String?, table: String) -> [Mapping]? {
        guard !checkDBConnection() else { return nil }
        guard let keyword = keyword, !keyword.isEmpty else { return [] }
        guard isValidTableName(table) else { return [] }
        return try? dbQueue.read { db in
            let sql = """
                SELECT _id, code, word, \(try LimePicks.number(table, row: "t", in: db)) AS score, basescore
                FROM \(table) AS t
                WHERE word = ?
                ORDER BY 4 DESC, _id
            """
            return try Row.fetchAll(db, sql: sql, arguments: [keyword]).map { row in
                var m = Mapping(id: (row.optInt64("_id") ?? 0),
                                code: (row.optString("code") ?? ""),
                                word: (row.optString("word") ?? ""),
                                score: (row.optInt("score") ?? 0),
                                baseScore: (row.optInt("basescore") ?? 0))
                m.recordType = Mapping.RecordType.exactMatchToWord
                return m
            }
        }
    }

    // MARK: - Related Phrases

    /// Returns related Mapping objects (for SearchServer). Throws version.
    /// A word that follows both the full word and its last character is listed once, in its first place. That is the
    /// pair of the full word.
    func getRelatedMappings(parentWord: String, limit: Int = 10) throws -> [Mapping] {
        try dbQueue.read { db in
            let hasMultipleCharacters = parentWord.unicodeScalars.count > 1
            let predicate = hasMultipleCharacters ? "(pword = ? OR pword = ?)" : "pword = ?"
            // Android-parity ordering (LimeDB.java getRelatedPhrase): full-word matches
            // first, then user score, then base score as SEPARATE sort keys — not their
            // sum. Score fields are returned separately like Android's Mapping.
            let sql = """
                SELECT pword, cword, COALESCE(score,0) AS score, COALESCE(basescore,0) AS basescore,
                       length(pword) AS parent_length
                FROM related WHERE \(predicate) AND cword IS NOT NULL
                ORDER BY parent_length DESC, score DESC, basescore DESC
            """
            var parents = [parentWord]
            if hasMultipleCharacters { parents.append(String(parentWord.unicodeScalars.last!)) }
            let rows = try Row.fetchCursor(db, sql: sql, arguments: StatementArguments(parents))
            var words = Set<String>(), result: [Mapping] = []
            // The limit counts different words, so it is not in the query.
            while result.count < limit, let row = try rows.next() {
                guard let word = row.optString("cword"), !word.isEmpty, words.insert(word).inserted else { continue }
                result.append(Mapping(id: 0, code: "", word: word,
                                      score: (row.optInt("score") ?? 0),
                                      baseScore: (row.optInt("basescore") ?? 0),
                                      recordType: Mapping.RecordType.relatedPhrase,
                                      pword: (row.optString("pword") ?? parentWord)))
            }
            return result
        }
    }

    /// Port of Android getRelatedPhrase() — returns Mapping list for UI display.
    func getRelatedPhrase(parentWord: String, limit: Int = 10) throws -> [Related] {
        try dbQueue.read { db in
            let sql = """
                SELECT _id, pword, cword, basescore, score
                FROM related
                WHERE pword = ? AND cword IS NOT NULL
                ORDER BY (COALESCE(basescore,0) + COALESCE(score,0)) DESC
                LIMIT ?
            """
            return try Row.fetchAll(db, sql: sql, arguments: [parentWord, limit]).map { row in
                Related(id:         (row.optInt64("_id") ?? 0),
                        parentWord: (row.optString("pword") ?? ""),
                        childWord:  (row.optString("cword") ?? ""),
                        score:      (row.optInt("score") ?? 0),
                        baseScore:  (row.optInt("basescore") ?? 0))
            }
        }
    }

    /// Port of Android getRelatedPhrase(pword, getAllRecords). Returns Mapping list.
    func getRelatedPhraseList(_ pword: String?, getAllRecords: Bool) -> [Mapping] {
        guard !checkDBConnection() else { return [] }
        guard let pword = pword, !pword.isEmpty else { return [] }
        let limit = getAllRecords ? LimeDB.FINAL_RESULT_LIMIT : LimeDB.INITIAL_RESULT_LIMIT
        var result: [Mapping] = []
        let rows: [Row]? = try? dbQueue.read { db in
            if pword.count > 1 {
                let last = String(pword.suffix(1))
                let sql = """
                    SELECT _id, pword, cword, basescore, score,
                           length(pword) AS len
                    FROM related
                    WHERE pword = ?
                       OR pword = ? AND cword IS NOT NULL
                    ORDER BY len DESC, score DESC, basescore DESC
                    LIMIT \(limit)
                """
                return try Row.fetchAll(db, sql: sql, arguments: [pword, last])
            } else {
                let sql = """
                    SELECT _id, pword, cword, basescore, score
                    FROM related
                    WHERE pword = ? AND cword IS NOT NULL
                    ORDER BY score DESC, basescore DESC
                    LIMIT \(limit)
                """
                return try Row.fetchAll(db, sql: sql, arguments: [pword])
            }
        }
        guard let rows = rows else { return [] }
        var rsize = 0
        for row in rows {
            guard let cword = row.optString("cword"), !cword.isEmpty else { continue }
            let rowPword = row.optString("pword") ?? pword
            var m = Mapping(id:        (row.optInt64("_id") ?? 0),
                            code:      "",
                            word:      cword,
                            score:     (row.optInt("score") ?? 0),
                            baseScore: (row.optInt("basescore") ?? 0),
                            pword:     rowPword)   // spec §14: populate pword
            m.recordType = Mapping.RecordType.relatedPhrase
            result.append(m)
            rsize += 1
        }
        if !getAllRecords && rsize == LimeDB.INITIAL_RESULT_LIMIT {
            var more = Mapping(id: 0, code: "has_more_records", word: "...", score: 0, baseScore: 0)
            more.recordType = Mapping.RecordType.hasMoreMark
            result.append(more)
        }
        return result
    }

    /// Check if a pword→cword pair exists in the related table. Returns Mapping? with id and score.
    func isRelatedPhraseExist(_ pword: String?, _ cword: String?) -> Mapping? {
        guard !checkDBConnection() else { return nil }
        guard let pword = pword, !pword.isEmpty else { return nil }
        return try? dbQueue.read { db in
            try isRelatedPhraseExist(pword, cword, db: db)
        }
    }

    /// Inner lookup that works on an already-open Database connection (avoids GRDB reentrance).
    private func isRelatedPhraseExist(_ pword: String, _ cword: String?, db: Database) throws -> Mapping? {
        let sql: String
        let args: StatementArguments
        if let cword = cword, !cword.isEmpty {
            sql = "SELECT _id, pword, cword, score, basescore FROM related WHERE pword = ? AND cword = ? LIMIT 1"
            args = [pword, cword]
        } else {
            sql = "SELECT _id, pword, cword, score, basescore FROM related WHERE pword = ? AND cword IS NULL LIMIT 1"
            args = [pword]
        }
        guard let row = try Row.fetchOne(db, sql: sql, arguments: args) else { return nil }
        var m = Mapping(id:        (row.optInt64("_id") ?? 0),
                        code:      "",
                        word:      (row.optString("cword") ?? ""),
                        score:     (row.optInt("score") ?? 0),
                        baseScore: (row.optInt("basescore") ?? 0))
        m.recordType = Mapping.RecordType.relatedPhrase
        return m
    }

#if DEBUG
    /// Only for tests: between the question where a pair goes and the write, and after a write that found the database busy
    var _beforePairWriteForTesting: (() -> Void)?
    var _whenPairWriteIsBusyForTesting: (() -> Void)?
#endif

    /// Add or update a pword→cword related phrase. Returns new score or -1.
    /// Mirrors Android addOrUpdateRelatedPhraseRecord(pword, cword) branch-for-branch.
    @discardableResult
    func addOrUpdateRelatedPhraseRecord(_ pword: String, _ cword: String?) -> Int {
        guard !checkDBConnection() else { return -1 }
        guard !pword.isEmpty else { return -1 }
        // Android line 1086: bail only when cword is non-null AND learning is disabled.
        if !learnRelatedWords && cword != nil { return -1 }
        // lime-core has the rule for signs, so LIME gives it the complete text.
        if let cword, !cword.isEmpty, keepsPairsInCore {
            ldSearch.learnPair(pword, cword)
            return usesOf(pword, cword)
        }
        var score = 1, isInCore = false
        #if DEBUG
        _beforePairWriteForTesting?()
        #endif
        // A write that finds the database busy keeps the pair and tries again, so no pair is dropped.
        while true {
        (score, isInCore) = (1, false)
        do {
            try dbQueue.write(.none) { db in
                // Ask again with the write lock. The first start writes its mark with it, so while this writes `related`, it reads it later.
                if let cword, !cword.isEmpty, try pairsAreInCore(db) {
                    isInCore = true
                    return
                }
                let munit = try isRelatedPhraseExist(pword, cword, db: db)
                if let m = munit {
                    score = m.score + 1
                    try db.execute(sql: "UPDATE related SET score = ? WHERE _id = ?",
                                   arguments: [score, m.id])
                } else {
                    try db.execute(
                        sql: "INSERT INTO related (pword, cword, score) VALUES (?, ?, ?)",
                        arguments: [pword, cword, score])
                }
                if let cword, !cword.isEmpty {
                    try journalHotLearning(db, table: "related", k1: pword, k2: cword)
                }
            }
            break
        } catch let error as DatabaseError where (error.resultCode == .SQLITE_BUSY || error.resultCode == .SQLITE_LOCKED)
                    && FileManager.default.fileExists(atPath: databasePath) {
            NSLog("LimeDB: a learned pair of words waits for the database: %@", "\(error)")
            #if DEBUG
            _whenPairWriteIsBusyForTesting?()
            #endif
            waitForOtherWriter()
        } catch {
            NSLog("LimeDB: a learned pair of words was not saved: %@", "\(error)")
            return -1
        }
        }
        if isInCore, let cword {
            ldSearch.learnPair(pword, cword)
            return usesOf(pword, cword)
        }
        return score
    }

    // MARK: - Score Update

    /// It waits with a connection of its own, so that the search for candidates goes on meanwhile.
    @discardableResult
    func waitForOtherWriter() -> Bool {
        guard FileManager.default.fileExists(atPath: databasePath) else { return false }
        do {
            try SyncDatabaseConnection(databaseURL: URL(fileURLWithPath: databasePath),
                                       busyTimeoutMilliseconds: 20_000).write { _ in }
            return true
        } catch {
            NSLog("LimeDB: the database is still busy: %@", "\(error)")
            return false
        }
    }

    /// The user picked a row of an input table. lime-core counts it in `ngram`, and `score` does not change. Not on the main thread.
    /// - Parameters:
    ///   - row: with the code of the table, and not only the typed keys
    func learnPick(_ row: Mapping, tableName: String, _ off: LimeLearn.Off) throws {
        guard isValidTableName(tableName) else { throw LimeDBError.invalidTableName(tableName) }
        guard !row.code.isEmpty, !row.word.isEmpty else { return }
        let pick = LdSearch.Pick(table: tableName, code: row.code, word: row.word, row: row.id)
        guard learnsWithLimeCore else { return try dbQueue.write(.scores) { try raiseScore(pick, $0) } }
        if !ldSearch.learnPick(pick, off), waitForOtherWriter() { ldSearch.finishWriting() }
    }

    private func raiseScore(_ pick: LdSearch.Pick) throws -> Bool {
        guard try !dbQueue.read(FirstStart.canSearch) else { return false }
        return try dbQueue.write(.scores) {
            guard try !FirstStart.canSearch($0) else { return false }
            try raiseScore(pick, $0)
            return true
        }
    }

    /// An exchange can have replaced the table since the candidate was read, and then its row number belongs to another word. So the code and the word
    /// decide, and the row number only between equal rows.
    private func raiseScore(_ pick: LdSearch.Pick, _ db: Database) throws {
        // The first start takes the larger number, so the new one must be larger than the count in `ngram` too.
        try db.execute(sql: """
            UPDATE \(pick.table) AS t SET score = \(LimePicks.largest(pick.table, row: "t", in: db)) + 1
            WHERE _id = (SELECT _id FROM \(pick.table) WHERE code = ? AND word = ? ORDER BY _id = ? DESC, _id LIMIT 1)
            """, arguments: [pick.code, pick.word, pick.row])
        guard db.changesCount > 0 else { return }
        try journalHotLearning(db, table: pick.table, k1: pick.code, k2: pick.word)
    }

    /// Only while `related` keeps the pairs. In lime-core the commit is the use of the pair. Android does the same in addScore.
    /// If the table has the pair twice, the shown one is the one that comes first.
    func raisePickedPair(_ picked: Mapping) throws {
        guard !keepsPairsInCore, let pword = picked.pword, !pword.isEmpty, !picked.word.isEmpty else { return }
        #if DEBUG
        _beforePairWriteForTesting?()
        #endif
        try dbQueue.write { db in
            // Asked again, as for a new pair. Then the commit is the use of the pair.
            guard try !pairsAreInCore(db) else { return }
            try db.execute(sql: """
                UPDATE related SET score = COALESCE(score, 0) + 1
                WHERE _id = (SELECT _id FROM related WHERE pword = ? AND cword = ?
                             ORDER BY COALESCE(score, 0) DESC, COALESCE(basescore, 0) DESC, _id LIMIT 1)
                """, arguments: [pword, picked.word])
            guard db.changesCount > 0 else { return }
            try journalHotLearning(db, table: "related", k1: pword, k2: picked.word)
        }
    }

    // MARK: - Mapping Record Upsert

    /// Upsert with current table name (convenience, mirrors Java addOrUpdateMappingRecord(code,word)).
    func addOrUpdateMappingRecord(_ code: String, _ word: String) {
        addOrUpdateMappingRecord(currentTableName, code, word, -1)
    }

    /// Full upsert with explicit table and score. score=-1 → auto-increment. Mirrors Java 4-arg overload.
    func addOrUpdateMappingRecord(_ table: String, _ code: String, _ word: String, _ score: Int) {
        guard !checkDBConnection() else { return }
        guard !code.isEmpty, !word.isEmpty else { return }
        guard isValidTableName(table) else { return }
        do {
            try dbQueue.write(.scores) { db in
                try addOrUpdateMappingRecord(table, code, word, score, db: db)
                try journalHotLearning(db, table: table, k1: code, k2: word)
            }
        } catch {
            return
        }
    }

    /// Throws variant for SearchServer (LD phrase learning).
    func addOrUpdateMappingRecord(code: String, word: String, tableName: String) throws {
        guard !checkDBConnection() else { return }
        guard !code.isEmpty, !word.isEmpty else { return }
        guard isValidTableName(tableName) else { throw LimeDBError.invalidTableName(tableName) }
        try dbQueue.write(.scores) { db in
            try addOrUpdateMappingRecord(tableName, code, word, -1, db: db)
            try journalHotLearning(db, table: tableName, k1: code, k2: word)
        }
    }

    private func addOrUpdateMappingRecord(_ table: String, _ code: String, _ word: String,
                                          _ score: Int, db: Database) throws {
        let existing = try Row.fetchOne(db,
            sql: "SELECT _id, score FROM \(table) WHERE code = ? AND word = ?",
            arguments: [code, word])
        if let ex = existing {
            // lime-core counts the phrase in `ngram`.
            if score == -1, try FirstStart.canSearch(db) { return }
            let newScore = score == -1 ? ((ex["score"] as Int? ?? 0) + 1) : score
            try db.execute(sql: "UPDATE \(table) SET score = ? WHERE _id = ?",
                           arguments: [newScore, ex["_id"] as Int64? ?? 0])
        } else {
            let insertScore = score == -1 ? 1 : score
            if table == "phonetic" {
                let noToneCode = code.replacingOccurrences(of: "[ 3467]",
                    with: "", options: .regularExpression)
                try db.execute(
                    sql: "INSERT INTO \(table) (code, word, score, basescore, code3r) VALUES (?,?,?,0,?)",
                    arguments: [code, word, insertScore, noToneCode])
            } else {
                try db.execute(
                    sql: "INSERT INTO \(table) (code, word, score, basescore) VALUES (?,?,?,0)",
                    arguments: [code, word, insertScore])
            }
        }
    }

    // MARK: - IM Config (setImConfig / getImConfig / removeImConfig / resetImConfig)

    /// Get one config value. Mirrors Java getImConfig(imCode, field).
    func getImConfig(_ imCode: String?, _ field: String?) -> String? {
        guard !checkDBConnection() else { return nil }
        guard let imCode = imCode, !imCode.isEmpty,
              let field = field, !field.isEmpty else { return nil }
        return try? dbQueue.read { db in
            try String.fetchOne(db,
                sql: "SELECT desc FROM im WHERE code = ? AND title = ? LIMIT 1",
                arguments: [imCode, field])
        }
    }

    /// Set a config value (delete + insert). Mirrors Java setImConfig(imCode, field, value).
    /// A version that begins with `lime-core-` is only for the tables of lime-core, and not for a file or a text of the user.
    static func ownVersion(_ text: String) -> String {
        var text = Substring(text)
        while text.lowercased().hasPrefix("lime-core-") { text = text.dropFirst("lime-core-".count).drop(while: \.isWhitespace) }
        return String(text)
    }

    func setImConfig(_ imCode: String?, _ field: String?, _ value: String?) {
        guard !checkDBConnection() else { return }
        guard let imCode = imCode, !imCode.isEmpty,
              let field = field, !field.isEmpty else { return }
        try? dbQueue.write(.none) { db in
            try db.execute(sql: "DELETE FROM im WHERE code = ? AND title = ?",
                           arguments: [imCode, field])
            if let v = value {
                try db.execute(
                    sql: "INSERT INTO im (code, title, desc) VALUES (?, ?, ?)",
                    arguments: [imCode, field, v])
            }
        }
    }

    /// Remove one config entry. Mirrors Java removeImConfig(imCode, field).
    func removeImConfig(_ imCode: String?, _ field: String?) {
        guard !checkDBConnection() else { return }
        guard let imCode = imCode, !imCode.isEmpty,
              let field = field, !field.isEmpty else { return }
        try? dbQueue.write(.none) { db in
            try db.execute(sql: "DELETE FROM im WHERE code = ? AND title = ?",
                           arguments: [imCode, field])
        }
    }

    /// Delete all im rows for an IM code. Mirrors Java resetImConfig(im).
    func resetImConfig(_ imCode: String?) {
        guard !checkDBConnection() else { return }
        guard let imCode = imCode, !imCode.isEmpty else { return }
        _ = deleteRecord("im", "code = ?", [imCode])
    }

    /// Returns the selection key string for an IM. Fallback "1234567890".
    func getSelkeyForIM(_ imCode: String) -> String {
        let key = getImConfig(imCode, "selkey")
        return (key?.isEmpty == false) ? key! : "1234567890"
    }

    // MARK: - IM Config List

    /// The tables of the desktop programs in the common schema (`desktop.sql` of lime-core). A complete backup of DIME has rows of `im` for them, but here
    /// they are no input methods.
    static let desktopTables = ["array40", "array_ext_b", "array_ext_cd", "array_ext_ej", "array_phrase", "array_shortcode", "array_special", "phonetic_symbol"]

    /// Returns raw im table rows filtered by code and/or configEntry.
    func getImConfigList(_ code: String?, _ configEntry: String?) -> [LimeImConfigRow] {
        guard !checkDBConnection() else { return [] }
        var whereClauses: [String] = []
        var args: [String] = []
        if let c = code, c.count > 1 {
            whereClauses.append("code = ?")
            args.append(c)
        } else {
            whereClauses.append("code NOT IN ('\(Self.desktopTables.joined(separator: "','"))')")
        }
        if let ce = configEntry, ce.count > 1 { whereClauses.append("title = ?"); args.append(ce) }
        let whereStr = whereClauses.isEmpty ? "" : " WHERE " + whereClauses.joined(separator: " AND ")
        let sql = "SELECT _id, code, title, desc, keyboard, disable, selkey, endkey, spacestyle FROM im\(whereStr) ORDER BY desc ASC"
        return (try? dbQueue.read { db in
            try Row.fetchAll(db, sql: sql, arguments: StatementArguments(args)).map { row in
                LimeImConfigRow(
                    id:         (row.optInt("_id") ?? 0),
                    code:       (row.optString("code") ?? ""),
                    title:      (row.optString("title") ?? ""),
                    desc:       (row.optString("desc") ?? ""),
                    keyboard:   (row.optString("keyboard") ?? ""),
                    disable:    Self.parseBoolFlag(row["disable"]),
                    selkey:     (row.optString("selkey") ?? ""),
                    endkey:     (row.optString("endkey") ?? ""),
                    spacestyle: (row.optString("spacestyle") ?? "")
                )
            }
        }) ?? []
    }

    /// Returns all registered IMs from the im table.
    /// The im table uses Android's key-value schema. Each IM has a seed/registration row
    /// (title = display label) plus key-value rows (title = field name, desc = value).
    /// Keyboard code is stored in the key-value row where title="keyboard", keyboard=code.
    /// Enabled state is stored in the key-value row where title="disable", desc="true"/"false".
    func getAllImConfigs() throws -> [ImConfig] {
        // Known key-value field names — rows with these titles are config entries, not IM seed rows.
        let kvFields: Set<String> = ["keyboard","disable","selkey","endkey","limeendkey","spacestyle",
                                     "imkeys","imkeynames","name","label","version"]
        let allRows = getImConfigList(nil, nil)

        // Group all rows by IM code.
        var grouped: [String: [LimeImConfigRow]] = [:]
        for row in allRows where !row.code.isEmpty {
            // LIME for Android notes the version of its English words under "dictionary". Neither one is an input method.
            if row.code == "emoji" || row.code == "dictionary" { continue }
            grouped[row.code, default: []].append(row)
        }

        return grouped.compactMap { (code, rows) -> ImConfig? in
            // Seed/registration row: title is the display label, not a config field name.
            // Legacy DBs may only contain kv rows; still surface them through the DB model
            // and resolve their display names below.
            guard let seedRow = rows.first(where: { !kvFields.contains($0.title) && !$0.title.isEmpty })
                    ?? rows.first(where: { $0.title == "name" })
                    ?? rows.first(where: { !$0.title.isEmpty })
            else { return nil }
            // Keyboard code: from key-value row (title="keyboard"), fall back to seed row column.
            let kbRow = rows.first(where: { $0.title == "keyboard" })
            let keyboardId = kbRow?.keyboard.isEmpty == false ? kbRow!.keyboard : seedRow.keyboard
            // Enabled state: from key-value row (title="disable", desc="true"/"false").
            let disableStr = rows.first(where: { $0.title == "disable" })?.desc ?? "false"
            let enabled = disableStr != "true"
            // Full name from title="name" config entry (mirrors Android LIME.IM_FULL_NAME / sidebar).
            // Legacy DBs may only have seed rows; keep the fallback here so UI lists and pickers
            // can consume the resolved label directly.
            let storedFullName = rows.first(where: { $0.title == "name" })?.desc ?? ""
            let fullName = storedFullName.isEmpty ? defaultImFullName(code, fallback: seedRow.title) : storedFullName
            // Display label: prefer the cloud DB's `name` kv row (e.g. "拼音輸入法"),
            // because for cloud-installed IMs the seedRow.title is an arbitrary
            // non-kv field (`source` / `amount` / `original` / `import`) — whichever
            // row happens to be first. The synthetic legacy registerIM flow stores
            // the friendly label in `seedRow.title`, so fall back to that.
            let label = fullName
            return ImConfig(
                id:                  Int64(seedRow.id),
                imName:              code,
                tableNick:           code,
                label:               label,
                fullName:            fullName,
                keyboardId:          keyboardId,
                keyboardLandscapeId: keyboardId,
                enabled:             enabled,
                sortOrder:           seedRow.id
            )
        }.sorted { $0.sortOrder < $1.sortOrder }
    }

    // MARK: - Keyboard Config

    /// Get keyboard config by code. Returns nil if not found.
    func getKeyboardConfig(_ keyboard: String?) -> KeyboardConfig? {
        guard !checkDBConnection() else { return nil }
        guard let keyboard = keyboard, !keyboard.isEmpty else { return nil }
        if keyboard == "lime" {
            return KeyboardConfig(id: 0, code: "lime", name: "LIME", desc: "LIME 預設鍵盤",
                                  type: "phone", image: "lime_keyboard_preview",
                                  imkb: "lime", imshiftkb: "lime_shift",
                                  engkb: "lime", engshiftkb: "lime_shift",
                                  symbolkb: "symbols", symbolshiftkb: "symbols_shift",
                                  isDisabled: false)
        }
        if keyboard == "phonetic" {
            return KeyboardConfig(id: 0, code: "phonetic", name: "注音", desc: "注音輸入法鍵盤",
                                  type: "phone", image: "phonetic_keyboard_preview",
                                  imkb: "lime_phonetic", imshiftkb: "lime_phonetic_shift",
                                  engkb: "lime", engshiftkb: "lime_shift",
                                  symbolkb: "symbols", symbolshiftkb: "symbols_shift",
                                  isDisabled: false)
        }
        // Hardcoded fallbacks for "wb" and "hs"
        if keyboard == "wb" {
            return KeyboardConfig(id: 0, code: "wb", name: "筆順五碼", desc: "筆順五碼輸入法鍵盤",
                                  type: "phone", image: "wb_keyboard_preview",
                                  imkb: "lime_wb", imshiftkb: "lime_wb",
                                  engkb: "lime_abc", engshiftkb: "lime_abc_shift",
                                  symbolkb: "symbols", symbolshiftkb: "symbols_shift",
                                  isDisabled: false)
        }
        if keyboard == "hs" {
            return KeyboardConfig(id: 0, code: "hs", name: "華象直覺", desc: "華象直覺輸入法鍵盤",
                                  type: "phone", image: "hs_keyboard_preview",
                                  imkb: "lime_hs", imshiftkb: "lime_hs_shift",
                                  engkb: "lime_abc", engshiftkb: "lime_abc_shift",
                                  symbolkb: "symbols", symbolshiftkb: "symbols_shift",
                                  isDisabled: false)
        }
        if keyboard == "limenum" {
            return KeyboardConfig(id: 0, code: "limenum", name: "LIMENUM", desc: "LIME+數字列鍵盤",
                                  type: "phone", image: "lime_keyboard_preview",
                                  imkb: "lime_number", imshiftkb: "lime_number_shift",
                                  engkb: "lime_number", engshiftkb: "lime_number_shift",
                                  symbolkb: "symbols", symbolshiftkb: "symbols_shift",
                                  isDisabled: false)
        }
        if keyboard == "cjnum" {
            return KeyboardConfig(id: 0, code: "cjnum", name: "倉頡數字", desc: "倉頡+數字列鍵盤",
                                  type: "phone", image: "cj_keyboard_preview",
                                  imkb: "lime_cj_number", imshiftkb: "lime_cj_number_shift",
                                  engkb: "lime_number", engshiftkb: "lime_number_shift",
                                  symbolkb: "symbols", symbolshiftkb: "symbols_shift",
                                  isDisabled: false)
        }
        if keyboard == "dayisym" {
            return KeyboardConfig(id: 0, code: "dayisym", name: "大易字根", desc: "大易字根鍵盤",
                                  type: "phone", image: "dayi_keyboard_preview",
                                  imkb: "lime_dayi_sym", imshiftkb: "lime_dayi_sym_shift",
                                  engkb: "lime", engshiftkb: "lime_shift",
                                  symbolkb: "symbols", symbolshiftkb: "symbols_shift",
                                  isDisabled: false)
        }
        // feat#159: hardcoded fallback for "limenumsym2" (三碼/tricode) — mirrors the
        // insertKeyboardIfAbsent seed row (ensureLimeNumSym2Keyboard) column-for-column,
        // matching Android's ensureLimeNumSym2Keyboard (LimeDB.java).
        if keyboard == "limenumsym2" {
            return KeyboardConfig(id: 0, code: "limenumsym2", name: "LIMENUMSYM2", desc: "LIME+數字符號鍵盤2",
                                  type: "phone", image: "lime_number_symbol_keyboard_priview",
                                  imkb: "lime_num_sym2", imshiftkb: "lime_num_sym2_shift",
                                  engkb: "lime_english_number", engshiftkb: "lime_english_shift",
                                  symbolkb: "symbols", symbolshiftkb: "symbols_shift",
                                  isDisabled: false)
        }
        if keyboard == "arraynum" {
            return KeyboardConfig(id: 0, code: "arraynum", name: "行列", desc: "行列+數字列鍵盤",
                                  type: "phone", image: "array_keyboard_preview",
                                  imkb: "lime_array_number", imshiftkb: "lime_array_number_shift",
                                  engkb: "lime_number", engshiftkb: "lime_number_shift",
                                  symbolkb: "symbols", symbolshiftkb: "symbols_shift",
                                  isDisabled: false)
        }
        if keyboard == "phonenum" {
            return KeyboardConfig(id: 0, code: "phonenum", name: "電話數字", desc: "電話數字鍵盤",
                                  type: "phone", image: "phonenum_keyboard_preview",
                                  imkb: "phone_simple", imshiftkb: "phone_simple",
                                  engkb: "lime", engshiftkb: "lime_shift",
                                  symbolkb: "symbols", symbolshiftkb: "symbols_shift",
                                  isDisabled: false)
        }
        if keyboard == "ez" {
            return KeyboardConfig(id: 0, code: "ez", name: "輕鬆", desc: "輕鬆輸入法鍵盤",
                                  type: "phone", image: "ez_keyboard_preview",
                                  imkb: "lime_ez", imshiftkb: "lime_ez_shift",
                                  engkb: "lime", engshiftkb: "lime_shift",
                                  symbolkb: "symbols", symbolshiftkb: "symbols_shift",
                                  isDisabled: false)
        }
        // Hardcoded fallback for "cj" (倉頡). cj4 (Haha Cangjie, #84) deletes its own
        // keyboard row in ensureCj4Schema and reuses the existing Cangjie keyboard, so
        // "cj" must always resolve even when the bundled keyboard catalog is absent.
        if keyboard == "cj" {
            return KeyboardConfig(id: 0, code: "cj", name: "倉頡", desc: "倉頡輸入法鍵盤",
                                  type: "phone", image: "cj_keyboard_preview",
                                  imkb: "lime_cj", imshiftkb: "lime_cj_shift",
                                  engkb: "lime", engshiftkb: "lime_shift",
                                  symbolkb: "symbols", symbolshiftkb: "symbols_shift",
                                  isDisabled: false)
        }
        return try? dbQueue.read { db in
            guard let row = try Row.fetchOne(db,
                sql: "SELECT * FROM keyboard WHERE code = ? LIMIT 1",
                arguments: [keyboard]) else { return nil }
            // Bind to TYPED OPTIONAL locals (see getKeyboardConfigList for the
            // rationale — inline `as T?` can hit the force-decode overload).
            let id:            Int64?  = row["_id"]
            let code:          String? = row["code"]
            let name:          String? = row["name"]
            let desc:          String? = row["desc"]
            let type:          String? = row["type"]
            let image:         String? = row["image"]
            let imkb:          String? = row["imkb"]
            let imshiftkb:     String? = row["imshiftkb"]
            let engkb:         String? = row["engkb"]
            let engshiftkb:    String? = row["engshiftkb"]
            let symbolkb:      String? = row["symbolkb"]
            let symbolshiftkb: String? = row["symbolshiftkb"]
            // The Android schema stores `disable` with mixed storage:
            // some rows hold TEXT ("true"/"false"), others hold INTEGER (0/1).
            // Any Swift-typed subscript (Int? or String?) fatal-errors on the
            // other storage class, so read the raw DatabaseValue and interpret
            // both forms ourselves.
            let isDisabled = Self.parseBoolFlag(row["disable"])
            return KeyboardConfig(
                id:            id ?? 0,
                code:          code ?? "",
                name:          name ?? "",
                desc:          desc ?? "",
                type:          type ?? "",
                image:         image ?? "",
                imkb:          imkb ?? "",
                imshiftkb:     imshiftkb ?? "",
                engkb:         engkb ?? "",
                engshiftkb:    engshiftkb ?? "",
                symbolkb:      symbolkb ?? "",
                symbolshiftkb: symbolshiftkb ?? "",
                isDisabled:    isDisabled
            )
        }
    }

    func getKeyboardConfigList() -> [KeyboardConfig]? {
        guard !checkDBConnection() else { return nil }
        return try? dbQueue.read { db in
            try Row.fetchAll(db,
                sql: "SELECT * FROM keyboard ORDER BY name ASC").map { row in
                // Bind every column to a TYPED OPTIONAL local first so Swift
                // dispatches to GRDB's optional `Row.subscript<Value>(_:) -> Value?`
                // overload. The compact `row["col"] as Int?` form can still hit the
                // non-optional force-decode overload, which crashes on NULL.
                let id:            Int64?  = row["_id"]
                let code:          String? = row["code"]
                let name:          String? = row["name"]
                let desc:          String? = row["desc"]
                let type:          String? = row["type"]
                let image:         String? = row["image"]
                let imkb:          String? = row["imkb"]
                let imshiftkb:     String? = row["imshiftkb"]
                let engkb:         String? = row["engkb"]
                let engshiftkb:    String? = row["engshiftkb"]
                let symbolkb:      String? = row["symbolkb"]
                let symbolshiftkb: String? = row["symbolshiftkb"]
                // Mixed TEXT/INTEGER storage — see parseBoolFlag.
                let isDisabled = Self.parseBoolFlag(row["disable"])
                return KeyboardConfig(
                    id:            id ?? 0,
                    code:          code ?? "",
                    name:          name ?? "",
                    desc:          desc ?? "",
                    type:          type ?? "",
                    image:         image ?? "",
                    imkb:          imkb ?? "",
                    imshiftkb:     imshiftkb ?? "",
                    engkb:         engkb ?? "",
                    engshiftkb:    engshiftkb ?? "",
                    symbolkb:      symbolkb ?? "",
                    symbolshiftkb: symbolshiftkb ?? "",
                    isDisabled:    isDisabled
                )
            }
        }
    }

    func getKeyboardInfo(_ keyboardCode: String, _ field: String) -> String? {
        guard !checkDBConnection() else { return nil }
        return try? dbQueue.read { db in
            guard let row = try Row.fetchOne(db,
                sql: "SELECT * FROM keyboard WHERE code = ? LIMIT 1",
                arguments: [keyboardCode]) else { return nil }
            // Safe optional cast — dispatches to GRDB's `-> Value?` subscript overload.
            let value: String? = row[field]
            return value
        }
    }

    /// Throws variant for getKeyboardList (used by keyboard extension).
    func getKeyboardList() throws -> [KeyboardConfig] {
        return getKeyboardConfigList() ?? []
    }

    // MARK: - IM Keyboard Assignment

    /// Mirrors Android setIMConfigKeyboard: remove existing key-value row then insert new one.
    func setIMConfigKeyboard(_ imCode: String, _ desc: String, _ keyboardCode: String) {
        guard !checkDBConnection() else { return }
        removeImConfig(imCode, "keyboard")
        try? dbQueue.write { db in
            try db.execute(
                sql: "INSERT INTO im (code, title, desc, keyboard) VALUES (?, ?, ?, ?)",
                arguments: [imCode, "keyboard", desc, keyboardCode])
        }
    }

    func setImConfigKeyboard(_ imCode: String, _ keyboard: KeyboardConfig) {
        setIMConfigKeyboard(imCode, keyboard.desc, keyboard.code)
    }

    /// Mirrors Android setImConfig(imCode, "disable", "true"/"false").
    func updateIMEnabled(imName: String, enabled: Bool) {
        setImConfig(imName, "disable", enabled ? "false" : "true")
    }

    func updateIMSortOrder(id: Int64, sortOrder: Int) throws {}

    // MARK: - Record List / Single Record

    func getRecordList(_ table: String, _ query: String?, searchByCode: Bool,
                       _ maximum: Int, _ offset: Int) -> [LimeRecord] {
        guard !checkDBConnection() else { return [] }
        guard isValidTableName(table) else { return [] }
        var whereClause: String
        if let q = query, !q.isEmpty {
            if searchByCode {
                let esc = q.replacingOccurrences(of: "'", with: "''")
                whereClause = "code LIKE '\(esc)%' AND ifnull(word, '') <> ''"
            } else {
                let esc = q.replacingOccurrences(of: "'", with: "''")
                whereClause = "word LIKE '%\(esc)%' AND ifnull(word, '') <> ''"
            }
        } else {
            whereClause = "ifnull(word, '') <> ''"
        }
        let orderCol = searchByCode ? "code" : "word"
        let limitStr = maximum > 0 ? " LIMIT \(maximum) OFFSET \(offset)" : ""
        return fetchRecords(table, where: whereClause, order: "\(orderCol) ASC\(limitStr)")
    }

    /// `table` must be a valid table name.
    private func fetchRecords(_ table: String, where whereClause: String, order: String) -> [LimeRecord] {
        let rows = try? dbQueue.read { db in
            try Row.fetchAll(db, sql: """
                SELECT _id, code, word, \(LimePicks.number(table, row: "t", in: db)) AS score, basescore, code3r
                FROM \(table) AS t WHERE \(whereClause) ORDER BY \(order)
                """)
        }
        return (rows ?? []).map { row in
            let rowId = (row.optInt64("_id") ?? 0)
            return LimeRecord(id: "\(rowId)",
                          code:      (row.optString("code") ?? ""),
                          word:      (row.optString("word") ?? ""),
                          score:     (row.optInt("score") ?? 0),
                          baseScore: (row.optInt("basescore") ?? 0),
                          code3r:    (row.optString("code3r") ?? ""))
        }
    }

    func getRecord(_ table: String, _ id: Int64) -> LimeRecord? {
        guard !checkDBConnection() else { return nil }
        let row: Row? = try? dbQueue.read { db in
            try Row.fetchOne(db,
                sql: "SELECT _id, code, word, \(LimePicks.number(table, row: "t", in: db)) AS score, basescore, code3r FROM \(table) AS t WHERE _id = ? LIMIT 1",
                arguments: [id])
        }
        guard let row = row else { return nil }
        return LimeRecord(id:        "\(id)",
                      code:      (row.optString("code") ?? ""),
                      word:      (row.optString("word") ?? ""),
                      score:     (row.optInt("score") ?? 0),
                      baseScore: (row.optInt("basescore") ?? 0),
                      code3r:    (row.optString("code3r") ?? ""))
    }

    // MARK: - Related Table Operations

    func getRelated(_ pword: String?, _ maximum: Int, _ offset: Int) -> [Related] {
        guard !checkDBConnection() else { return [] }
        if keepsPairsInCore { return pageOfPairs(pword, maximum, offset) }
        var whereParts: [String] = []
        var args: [String] = []
        var searchPword = pword
        var cwordFilter = ""
        if let p = pword, p.count > 1 {
            cwordFilter = String(p.dropFirst())
            searchPword = String(p.prefix(1))
        }
        if let p = searchPword, !p.isEmpty {
            whereParts.append("pword = ?"); args.append(p)
        }
        if !cwordFilter.isEmpty {
            whereParts.append("cword LIKE ?")
            args.append(cwordFilter + "%")
        }
        whereParts.append("ifnull(cword, '') <> ''")
        let whereStr = whereParts.joined(separator: " AND ")
        let limitStr = maximum > 0 ? " LIMIT \(maximum) OFFSET \(offset)" : ""
        let sql = "SELECT _id, pword, cword, basescore, score FROM related WHERE \(whereStr) ORDER BY score DESC, basescore DESC\(limitStr)"
        return (try? dbQueue.read { db in
            try Row.fetchAll(db, sql: sql, arguments: StatementArguments(args)).map { row in
                Related(id:         (row.optInt64("_id") ?? 0),
                        parentWord: (row.optString("pword") ?? ""),
                        childWord:  (row.optString("cword") ?? ""),
                        score:      (row.optInt("score") ?? 0),
                        baseScore:  (row.optInt("basescore") ?? 0))
            }
        }) ?? []
    }

    func searchRelatedForManagement(_ query: String?, _ maximum: Int, _ offset: Int) -> [Related] {
        guard !checkDBConnection() else { return [] }
        if keepsPairsInCore { return pageOfPairs(query, maximum, offset) }
        let filter = relatedManagementFilter(query)
        let limit = maximum > 0 ? " LIMIT \(maximum) OFFSET \(offset)" : ""
        let sql = "SELECT _id, pword, cword, basescore, score FROM related WHERE \(filter.whereClause) ORDER BY score DESC, basescore DESC\(limit)"
        return (try? dbQueue.read { db in
            try Row.fetchAll(db, sql: sql, arguments: StatementArguments(filter.args)).map { row in
                Related(id:         (row.optInt64("_id") ?? 0),
                        parentWord: (row.optString("pword") ?? ""),
                        childWord:  (row.optString("cword") ?? ""),
                        score:      (row.optInt("score") ?? 0),
                        baseScore:  (row.optInt("basescore") ?? 0))
            }
        }) ?? []
    }

    func countRelatedForManagement(_ query: String?) -> Int {
        if keepsPairsInCore { return pageOfPairs(query, 0, 0).count }
        let filter = relatedManagementFilter(query)
        return countRecords("related", filter.whereClause,
                            filter.args.isEmpty ? nil : filter.args)
    }

    private func relatedManagementFilter(_ query: String?) -> (whereClause: String, args: [String]) {
        let base = "ifnull(cword, '') <> ''"
        guard let trimmed = query?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return (base, []) }
        let escaped = trimmed
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
        let whereClause = base + " AND pword LIKE ? ESCAPE '\\'"
        return (whereClause, [escaped + "%"])
    }

    // MARK: - Backup / Restore

    func backupUserRecords(_ table: String) {
        guard !checkDBConnection() else { return }
        let backupTable = table + "_user"
        try? dbQueue.write { db in
            try db.execute(sql: "DROP TABLE IF EXISTS \(backupTable)")
            try db.execute(sql: """
                CREATE TABLE \(backupTable) AS
                SELECT * FROM \(table) AS t
                WHERE word IS NOT NULL AND \(LimePicks.largest(table, row: "t", in: db)) > 0
                ORDER BY score DESC
            """)
        }
    }

    func checkBackupTable(_ table: String) -> Bool {
        guard !checkDBConnection() else { return false }
        guard !table.isEmpty else { return false }
        let backupTable = table + "_user"
        guard tableExists(backupTable) else { return false }
        return countRecords(backupTable, nil, nil) > 0
    }

    func dropBackupTable(_ table: String) -> Bool {
        guard !checkDBConnection() else { return false }
        guard isValidTableName(table) else { return false }
        let backupTable = table + "_user"
        try? dbQueue.write { db in
            try db.execute(sql: "DROP TABLE IF EXISTS \(backupTable)")
        }
        return true
    }

    @discardableResult
    func restoreUserRecords(_ table: String) -> Int {
        guard !checkDBConnection() else { return 0 }
        guard !table.isEmpty, isValidTableName(table) else { return 0 }
        let backupTable = table + "_user"
        guard tableExists(backupTable) else { return 0 }
        do {
            return try dbQueue.write { db in
                let records = try Row.fetchAll(db, sql: """
                    SELECT code, word, score FROM \(backupTable)
                    WHERE code IS NOT NULL AND code <> ''
                      AND word IS NOT NULL AND word <> ''
                    """)
                for row in records {
                    let code = row.optString("code") ?? ""
                    let word = row.optString("word") ?? ""
                    let score = row.optInt("score") ?? 0
                    try addOrUpdateMappingRecord(table, code, word, score, db: db)
                    try journalHotLearning(db, table: table, k1: code, k2: word)
                }
                try FirstStart.runAgain(in: db)
                return records.count
            }
        } catch {
            return 0
        }
    }

    func getBackupTableRecords(_ backupTableName: String) -> [[String: Any]]? {
        guard !checkDBConnection() else { return nil }
        guard let _ = backupTableName.range(of: "_user"), backupTableName.hasSuffix("_user") else { return nil }
        let base = String(backupTableName.dropLast(5))
        guard isValidTableName(base) else { return nil }
        return try? dbQueue.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM \(backupTableName)").map { row in
                var dict: [String: Any] = [:]
                for col in row.columnNames {
                    dict[col] = row[col]
                }
                return dict
            }
        }
    }

    // MARK: - Clear Table

    func clearTable(_ table: String) {
        guard !checkDBConnection() else { return }
        guard isValidTableName(table) else { return }
        try? dbQueue.write { db in
            try db.execute(sql: "DELETE FROM \(table)")
        }
        resetImConfig(table)
    }

    // MARK: - Check and Update Related Table

    func checkAndUpdateRelatedTable() {
        guard !checkDBConnection() else { return }
        try? dbQueue.write { db in
            // Ensure indexes exist
            try? db.execute(sql: "CREATE INDEX IF NOT EXISTS related_idx_pword ON related (pword)")
            try? db.execute(sql: "CREATE INDEX IF NOT EXISTS related_idx_cword ON related (cword)")
        }
    }

    // MARK: - checkPhoneticKeyboardSetting (no-op on iOS — no physical keyboard)

    func checkPhoneticKeyboardSetting() {
        // No physical keyboard types on iOS; no-op.
    }

    // MARK: - Key to Key Name (mirrors Android keyToKeyName)

    /// Converts input codes to display-friendly symbols (e.g. "1" → "ㄅ" for phonetic).
    func keyToKeyName(_ code: String?, _ table: String, _ composingText: Bool) -> String {
        guard let code = code else { return "" }
        if composingText && code.count > LimeDB.COMPOSING_CODE_LENGTH_LIMIT { return code }

        if composingText, table == "phonetic", code == lastCode, let reading = lastReading {
            return keyToKeyName(reading, table, false)
        }
        let kbType = phoneticKeyboardType
        // For ET26/HSU composing display, use a keyboard-type-specific cache slot
        // so the dual-map tables don't collide with the standard BPMF map.
        var keyTable = table
        if composingText && (table == "phonetic" || table == "et41" || table == "et_41" || table == "eten") {
            if kbType.hasPrefix("eten26") || kbType == "et26" || kbType.hasPrefix("hsu") ||
               kbType == "et_41" || kbType == "eten" {
                keyTable = table + kbType
            }
        }

        // Load key map if not cached
        var keyMap = keysDefMap[keyTable] ?? [:]
        var finalMap = keysDefMap["final_" + keyTable]
        if keyMap.isEmpty {
            let keyString: String
            let keynameString: String
            var finalKeynameString: String? = nil
            switch table {
            case "phonetic", "et41", "et_41", "eten":
                if composingText && (kbType.hasPrefix("eten26") || kbType == "et26") {
                    keyString          = LimeDB.ETEN26_KEY
                    keynameString      = LimeDB.ETEN26_CHAR_INITIAL
                    finalKeynameString = LimeDB.ETEN26_CHAR_FINAL
                } else if composingText && kbType.hasPrefix("hsu") {
                    keyString          = LimeDB.HSU_KEY
                    keynameString      = LimeDB.HSU_CHAR_INITIAL
                    finalKeynameString = LimeDB.HSU_CHAR_FINAL
                } else if composingText && (kbType == "et_41" || kbType == "eten") {
                    keyString     = LimeDB.ETEN_KEY
                    keynameString = LimeDB.ETEN_CHAR
                } else {
                    keyString     = LimeDB.BPMF_KEY
                    keynameString = LimeDB.BPMF_CHAR
                }
            case "cj", "cj4", "scj", "cj5", "ecj":
                keyString = LimeDB.CJ_KEY
                keynameString = LimeDB.CJ_CHAR
            case "dayi":
                keyString = LimeDB.DAYI_KEY
                keynameString = LimeDB.DAYI_CHAR
            case "array":
                // Only 行列30 ("array") uses the array keyname map (e.g. ',' → "8v").
                // 行列10 ("array10") deliberately has NO keyname conversion — mirrors
                // Android, where keyToKeyName switches on DB_TABLE_ARRAY ("array") only
                // and "array10" falls through to default (returns the raw typed code).
                // This is also why ',' / '.' show as themselves on array10 instead of
                // their array root keynames.
                keyString = LimeDB.ARRAY_KEY
                keynameString = LimeDB.ARRAY_CHAR
            default:
                // Try loading from im table
                let ks = getImConfig(table, "imkeys") ?? ""
                let kn = getImConfig(table, "imkeynames") ?? ""
                if !ks.isEmpty && !kn.isEmpty {
                    var km: [String: String] = [:]
                    let chars = Array(ks)
                    let names = kn.components(separatedBy: "|")
                    for (i, c) in chars.enumerated() {
                        if i < names.count { km[String(c)] = names[i] }
                    }
                    km["|"] = "|"
                    keysDefMap[keyTable] = km
                    keyMap = km
                }
                // Passthrough if no map found
                if keyMap.isEmpty { return code }
                return buildKeyName(code: code, keyMap: keyMap)
            }
            var km: [String: String] = [:]
            let chars = Array(keyString)
            let names = keynameString.components(separatedBy: "|")
            for (i, c) in chars.enumerated() {
                if i < names.count { km[String(c)] = names[i] }
            }
            km["|"] = "|"
            // Build and cache final map for dual-map keyboards. It comes first: who finds the other map needs both.
            if let fns = finalKeynameString {
                var fkm: [String: String] = [:]
                let fnames = fns.components(separatedBy: "|")
                for (i, c) in chars.enumerated() {
                    if i < fnames.count { fkm[String(c)] = fnames[i] }
                }
                fkm["|"] = "|"
                keysDefMap["final_" + keyTable] = fkm
                finalMap = fkm
            }
            keysDefMap[keyTable] = km
            keyMap = km
        }
        if let finalMap {
            return buildKeyNameDual(code: code, initialMap: keyMap, finalMap: finalMap, kbType: kbType)
        }
        return buildKeyName(code: code, keyMap: keyMap)
    }

    private func buildKeyName(code: String, keyMap: [String: String]) -> String {
        var result = ""
        for ch in code {
            if let name = keyMap[String(ch)] { result += name }
        }
        return result.isEmpty ? code : result
    }

    /// Position-dependent dual-map key name conversion for ET26/HSU composing display.
    /// Mirrors Android keyToKeyName() lines 1677–1726.
    private func buildKeyNameDual(code: String,
                                   initialMap: [String: String],
                                   finalMap: [String: String],
                                   kbType: String) -> String {
        if code.count == 1 {
            // ET26: only "always initial" keys (qwdfjk) show a name for single char
            // HSU: always use initial map for single char
            let useInitial: Bool
            if kbType.hasPrefix("hsu") {
                useInitial = true
            } else {
                useInitial = LimeDB.ETEN26_ALWAYS_INITIAL_CHARS.contains(code)
            }
            guard useInitial, let c = initialMap[code] else { return code }
            return c.trimmingCharacters(in: .whitespaces)
        }
        // Multi-char: position 0 = initial map; position i > 0 = check trigger regex
        let triggerRegex = kbType.hasPrefix("hsu") ? LimeDB.HSU_INITIAL_TRIGGER_REGEX
                                                    : LimeDB.ETEN26_INITIAL_TRIGGER_REGEX
        var result = ""
        let codeChars = Array(code)
        for i in codeChars.indices {
            let s = String(codeChars[i])
            let c: String?
            if i == 0 {
                c = initialMap[s]
            } else {
                let prefix = String(code.prefix(i))
                let atInitial = i > 1 &&
                    prefix.range(of: triggerRegex, options: .regularExpression) != nil
                c = atInitial ? initialMap[s] : finalMap[s]
            }
            if let c { result += c.trimmingCharacters(in: .whitespaces) }
        }
        return result.isEmpty ? code : result
    }

    // MARK: - Code Remapping (spec §5 preProcessingRemappingCode)

    // Shifted-key remap for standard Phonetic / Dayi / EZ — from spec §5
    // "!" → "1", "@" → "2", ... ")" → "0" (shift+digit → digit)
    private static let SHIFTED_NUMERIC_KEY    = "!@#$%^&*()"
    private static let SHIFTED_NUMERIC_REMAP  = "1234567890"
    // Shift+symbol keys for phonetic: "<>?_:+\"" → ",./-;='"
    // Mirrors Android: SHIFTED_SYMBOL_KEY = "<>?_:+\"" (7 chars: < > ? _ : + ")
    private static let SHIFTED_SYMBOL_KEY     = "<>?_:+\""
    private static let SHIFTED_SYMBOL_REMAP   = ",./-;='"
    // Array IM: shifted-symbol-only remap (no numeric remap)
    // (uses same SHIFTED_SYMBOL_KEY → SHIFTED_SYMBOL_REMAP tables as phonetic)

    // ETEN-41 remap: typed key on ETEN keyboard → standard phonetic DB code.
    // Values ported from LimeDB.java ETEN_KEY / ETEN_KEY_REMAP.
    private static let ETEN_KEY       = "abcdefghijklmnopqrstuvwxyz12347890-=;',./!@#$&*()<>?_+:\""
    private static let ETEN_KEY_REMAP = "81v2uzrc9bdxasiqoknwme,j.l7634f0p;/-yh5tg7634f0p;5tg/yh-"
    private static let ETEN_CHAR      =
        "ㄚ|ㄅ|ㄒ|ㄉ|ㄧ|ㄈ|ㄐ|ㄏ|ㄞ|ㄖ|ㄎ|ㄌ|ㄇ|ㄋ|ㄛ|ㄆ|ㄟ|ㄜ|ㄙ|ㄊ|ㄩ|ㄍ|ㄝ|ㄨ|ㄡ|ㄠ" +
        "|˙|ˊ|ˇ|ˋ|ㄑ|ㄢ|ㄣ|ㄤ|ㄥ|ㄦ|ㄗ|ㄘ|ㄓ|ㄔ|ㄕ|˙|ˊ|ˇ|ˋ|ㄑ|ㄢ|ㄣ|ㄤ|ㄓ|ㄔ|ㄕ|ㄥ|ㄦ|ㄗ|ㄘ"

    // ETEN-26 dual-remap: 26-key phonetic, position-dependent.
    // Values ported from LimeDB.java ETEN26_KEY / ETEN26_KEY_REMAP_INITIAL / ETEN26_KEY_REMAP_FINAL.
    // Exception keys (always use INITIAL even when single char): q w d f j k
    // Position trigger: if composing ends with [dfjk ] → next char is initial
    private static let ETEN26_ALWAYS_INITIAL_CHARS = "qwdfjk"
    private static let ETEN26_INITIAL_TRIGGER_REGEX = "[dfjk ]$"
    private static let ETEN26_KEY           = "qazwsxedcrfvtgbyhnujmikolp,."
    private static let ETEN26_REMAP_INITIAL = "y8lhnju2vkzewr1tcsmba9dixq<>"
    private static let ETEN26_REMAP_FINAL   = "y8lhnju7vk6ewr1tcsm3a94ixq<>"

    // HSU dual-remap: 26-key phonetic, position-dependent.
    // Values ported from LimeDB.java HSU_KEY / HSU_KEY_REMAP_INITIAL / HSU_KEY_REMAP_FINAL.
    // Exception keys (always use INITIAL when single char): a e s d f j
    // Position trigger: if composing ends with [sdfj ] → next char is initial
    private static let HSU_ALWAYS_INITIAL_CHARS = "aesdfj"
    private static let HSU_INITIAL_TRIGGER_REGEX = "[sdfj ]$"
    private static let HSU_KEY           = "azwsxedcrfvtgbyhnujmikolpq,."
    private static let HSU_REMAP_INITIAL = "hylnju2vbzfwe18csm5a9d.xq`<>"
    private static let HSU_REMAP_FINAL   = "hyl7ju6vb3fwe18csm4a9d.xq`<>"

    // ETEN26 / HSU composing display char tables (mirrors Android ETEN26_CHAR_INITIAL/FINAL, HSU_CHAR_INITIAL/FINAL)
    private static let ETEN26_CHAR_INITIAL =
        "(ㄗ/ㄟ)|ㄚ|ㄠ|(ㄘ/ㄝ)|ㄙ|ㄨ|ㄧ|ㄉ|(ㄕ/ㄒ)|ㄜ|ㄈ|(ㄍ/ㄑ)|(ㄊ/ㄤ)|(ㄐ/ㄓ)|ㄅ|ㄔ|(ㄏ/ㄦ)|(ㄋ/ㄣ)|ㄩ|ㄖ|(ㄇ/ㄢ)|ㄞ|ㄎ|ㄛ|(ㄌ/ㄥ)|(ㄆ/ㄡ)|，|。"
    private static let ETEN26_CHAR_FINAL =
        "(ㄗ/ㄟ)|ㄚ|ㄠ|(ㄘ/ㄝ)|ㄙ|ㄨ|ㄧ|˙|(ㄕ/ㄒ)|ㄜ|ˊ|(ㄍ/ㄑ)|(ㄊ/ㄤ)|(ㄐ/ㄓ)|ㄅ|ㄔ|(ㄏ/ㄦ)|(ㄋ/ㄣ)|ㄩ|ˇ|(ㄇ/ㄢ)|ㄞ|ˋ|ㄛ|(ㄌ/ㄥ)|(ㄆ/ㄡ)|，|。"
    private static let HSU_CHAR_INITIAL =
        "(ㄘ/ㄟ)|ㄗ|ㄠ|ㄙ|ㄨ|(ㄧ/ㄝ)|ㄉ|(ㄕ/ㄒ)|ㄖ|ㄈ|(ㄔ/ㄑ)|ㄊ|(ㄍ/ㄜ)|ㄅ|ㄚ|(ㄏ/ㄛ)|(ㄋ/ㄣ)|ㄩ|(ㄐ/ㄓ)|(ㄇ/ㄢ)|ㄞ|(ㄎ/ㄤ)|ㄡ|(ㄌ/ㄥ/ㄦ)|ㄆ|q|，|。"
    private static let HSU_CHAR_FINAL =
        "(ㄘ/ㄟ)|ㄗ|ㄠ|(ㄙ/˙)|ㄨ|(ㄧ/ㄝ)|(ㄉ/ˊ)|(ㄕ/ㄒ)|ㄖ|(ㄈ/ˇ)|(ㄔ/ㄑ)|ㄊ|(ㄍ/ㄜ)|ㄅ|ㄚ|(ㄏ/ㄛ)|(ㄋ/ㄣ)|ㄩ|(ㄐ/ㄓ/ˋ)|(ㄇ/ㄢ)|ㄞ|(ㄎ/ㄤ)|ㄡ|(ㄥ/ㄦ)|ㄆ|q|，|。"

    /// Converts a raw input code string to the canonical form expected by the current
    /// phonetic table, based on `phoneticKeyboardType`. Called in getMappingByCode()
    /// for phonetic-family IMs. (spec §5)
    func preProcessingRemappingCode(_ code: String?) -> String {
        guard let code = code, !code.isEmpty else { return "" }

        let table = currentTableName
        let kbType = phoneticKeyboardType
        let cacheKey = table + "|" + kbType

        // Apply shifted-key remap for phonetic / dayi / ez / array IMs
        let shiftedCode = applyShiftedKeyRemap(code, tableName: table)

        // Phonetic key remapping (ETEN / HSU etc.) only applies when the *current table*
        // is a phonetic-family IM. Without this guard, a saved phoneticKeyboardType of
        // e.g. "eten26" would be applied to Dayi/Array/EZ codes and corrupt the query.
        let isPhoneticFamily = table.hasPrefix("phonetic") || table.hasPrefix("et") ||
                               table.hasPrefix("hsu")
        guard isPhoneticFamily else { return shiftedCode }

        // Match Android's startsWith-based branching so the `_symbol` variants
        // (eten26_symbol, hsu_symbol) route to the same dual-map remap as their
        // non-`_symbol` counterparts.
        if kbType == "et_41" || kbType == "eten" {
            // ETEN 41-key: single remap table
            let map = buildOrGetSingleMap(
                cacheKey: cacheKey,
                keys: LimeDB.ETEN_KEY,
                remap: LimeDB.ETEN_KEY_REMAP)
            return applyCharMap(shiftedCode, map: map)
        } else if kbType.hasPrefix("eten26") || kbType == "et26" {
            // ETEN 26-key (incl. eten26_symbol): dual remap with position detection
            let initMap  = buildOrGetDualMap(cacheKey: cacheKey + "|I",
                                              keys: LimeDB.ETEN26_KEY,
                                              remap: LimeDB.ETEN26_REMAP_INITIAL,
                                              cache: \.remapCacheInitial)
            let finalMap = buildOrGetDualMap(cacheKey: cacheKey + "|F",
                                              keys: LimeDB.ETEN26_KEY,
                                              remap: LimeDB.ETEN26_REMAP_FINAL,
                                              cache: \.remapCacheFinal)
            return applyDualRemap(shiftedCode,
                                  initial: initMap, final: finalMap,
                                  alwaysInitial: LimeDB.ETEN26_ALWAYS_INITIAL_CHARS,
                                  triggerRegex: LimeDB.ETEN26_INITIAL_TRIGGER_REGEX)
        } else if kbType.hasPrefix("hsu") {
            // HSU (incl. hsu_symbol): dual remap with position detection
            let initMap  = buildOrGetDualMap(cacheKey: cacheKey + "|I",
                                              keys: LimeDB.HSU_KEY,
                                              remap: LimeDB.HSU_REMAP_INITIAL,
                                              cache: \.remapCacheInitial)
            let finalMap = buildOrGetDualMap(cacheKey: cacheKey + "|F",
                                              keys: LimeDB.HSU_KEY,
                                              remap: LimeDB.HSU_REMAP_FINAL,
                                              cache: \.remapCacheFinal)
            return applyDualRemap(shiftedCode,
                                  initial: initMap, final: finalMap,
                                  alwaysInitial: LimeDB.HSU_ALWAYS_INITIAL_CHARS,
                                  triggerRegex: LimeDB.HSU_INITIAL_TRIGGER_REGEX)
        } else {
            // Standard phonetic: shifted-key remap only
            return shiftedCode
        }
    }

    // MARK: - Remap Helpers

    private func applyShiftedKeyRemap(_ code: String, tableName: String) -> String {
        let isPhoneticLike = tableName.hasPrefix("phonetic") || tableName.hasPrefix("et") ||
                             tableName.hasPrefix("hsu") || tableName == "dayi" || tableName == "ez"
        let isArray = tableName.hasPrefix("array")
        guard isPhoneticLike || isArray else { return code }

        var result = ""
        for ch in code {
            let s = String(ch)
            if !isArray, let i = LimeDB.SHIFTED_NUMERIC_KEY.firstIndex(of: ch) {
                let idx = LimeDB.SHIFTED_NUMERIC_KEY.distance(
                    from: LimeDB.SHIFTED_NUMERIC_KEY.startIndex, to: i)
                result += String(LimeDB.SHIFTED_NUMERIC_REMAP[
                    LimeDB.SHIFTED_NUMERIC_REMAP.index(
                        LimeDB.SHIFTED_NUMERIC_REMAP.startIndex, offsetBy: idx)])
            } else if let i = LimeDB.SHIFTED_SYMBOL_KEY.firstIndex(of: ch) {
                let idx = LimeDB.SHIFTED_SYMBOL_KEY.distance(
                    from: LimeDB.SHIFTED_SYMBOL_KEY.startIndex, to: i)
                result += String(LimeDB.SHIFTED_SYMBOL_REMAP[
                    LimeDB.SHIFTED_SYMBOL_REMAP.index(
                        LimeDB.SHIFTED_SYMBOL_REMAP.startIndex, offsetBy: idx)])
            } else {
                result += s
            }
        }
        return result
    }

    private func buildOrGetSingleMap(cacheKey: String, keys: String, remap: String) -> [Character: Character] {
        if let cached = remapCacheInitial[cacheKey] { return cached }
        var map: [Character: Character] = [:]
        let ks = Array(keys)
        let rs = Array(remap)
        for (i, k) in ks.enumerated() where i < rs.count {
            map[k] = rs[i]
        }
        remapCacheInitial[cacheKey] = map
        return map
    }

    private func buildOrGetDualMap(cacheKey: String, keys: String, remap: String,
                                    cache: ReferenceWritableKeyPath<LimeDB, [String: [Character: Character]]>) -> [Character: Character] {
        if let cached = self[keyPath: cache][cacheKey] { return cached }
        var map: [Character: Character] = [:]
        let ks = Array(keys)
        let rs = Array(remap)
        for (i, k) in ks.enumerated() where i < rs.count {
            map[k] = rs[i]
        }
        self[keyPath: cache][cacheKey] = map
        return map
    }

    private func applyCharMap(_ code: String, map: [Character: Character]) -> String {
        String(code.map { map[$0] ?? $0 })
    }

    private func applyDualRemap(_ code: String,
                                 initial: [Character: Character],
                                 final finalMap: [Character: Character],
                                 alwaysInitial: String,
                                 triggerRegex: String) -> String {
        var result = ""
        var accumulated = ""
        let alwaysSet = Set(alwaysInitial)
        let regex = try? NSRegularExpression(pattern: triggerRegex)
        for ch in code {
            // Determine if this character is at initial position
            let atInitial: Bool
            if code.count == 1 {
                atInitial = alwaysSet.contains(ch)
            } else if accumulated.isEmpty {
                atInitial = true
            } else {
                // Check if accumulated code ends with a trigger sequence
                let range = NSRange(accumulated.startIndex..., in: accumulated)
                atInitial = accumulated.count > 1 &&
                    regex?.firstMatch(in: accumulated, range: range) != nil
            }
            let remapped = atInitial ? (initial[ch] ?? ch) : (finalMap[ch] ?? ch)
            result += String(remapped)
            accumulated += String(ch)
        }
        return result
    }

    // MARK: - Cache Reset

    /// Clears all in-memory caches (remap, key-name).
    /// Call when the user switches IM tables or phonetic keyboard type.
    func resetCache() {
        remapCacheInitial.removeAll()
        remapCacheFinal.removeAll()
        keysDefMap.removeAll()
        lastReading = nil
    }

    // MARK: - Code List String by Word (reverse lookup with key names)

    /// Reverse lookup with optional table override (mirrors Android getReverseLogupTable() preference).
    /// Passing `nil` uses `currentTableName`.
    func getCodeListStringByWord(_ keyword: String, table: String? = nil) -> String? {
        guard !checkDBConnection() else { return nil }
        let lookupTable = table ?? currentTableName
        guard let results = getMappingByWord(keyword, table: lookupTable),
              !results.isEmpty else { return nil }
        var parts: [String] = []
        for m in results {
            let keyname = keyToKeyName(m.code, lookupTable, false)
            if parts.isEmpty { parts.append(m.word + "=" + keyname) }
            else { parts.append(keyname) }
        }
        return parts.joined(separator: "; ")
    }

    // MARK: - Query With Pagination (mirrors Android queryWithPagination)

    /// Returns records from a table with optional WHERE clause and pagination.
    func queryWithPagination(_ table: String, _ whereClause: String?, _ whereArgs: [String]?,
                              _ orderBy: String?, _ limit: Int, _ offset: Int) -> [[String: Any]]? {
        guard !checkDBConnection() else { return nil }
        guard isValidTableName(table) else { return nil }
        var sql = "SELECT * FROM \(table)"
        var args: StatementArguments = []
        if let wc = whereClause, !wc.isEmpty {
            sql += " WHERE \(wc)"
            args = StatementArguments(whereArgs ?? [])
        }
        if let ob = orderBy, !ob.isEmpty { sql += " ORDER BY \(ob)" }
        if limit > 0 { sql += " LIMIT \(limit) OFFSET \(offset)" }
        return try? dbQueue.read { db in
            try Row.fetchAll(db, sql: sql, arguments: args).map { row in
                var dict: [String: Any] = [:]
                for col in row.columnNames { dict[col] = row[col] }
                return dict
            }
        }
    }

    // MARK: - Raw Query

    /// Execute a SELECT query with strict table-name validation. Returns row dicts or nil.
    /// Hardened: rejects multi-statement queries, subqueries, joins, and any FROM target
    /// not in the canonical allowlist (`isValidTableName`). Rejects pragma_*/sqlite_master.
    func rawQuery(_ query: String?) -> [[String: Any]]? {
        guard !checkDBConnection() else { return nil }
        guard let query = query, !query.isEmpty else { return nil }
        let lower = query.lowercased().trimmingCharacters(in: .whitespaces)
        // Must be a single SELECT — no semicolons (defeats statement chaining).
        guard lower.hasPrefix("select"), !lower.contains(";") else { return nil }
        // Disallow subqueries, joins, CTEs, and table-valued functions.
        let banned = [" join ", "(select", " with ", "pragma_", "sqlite_master", "sqlite_schema"]
        for needle in banned where lower.contains(needle) { return nil }
        // Strict regex: capture exactly one table identifier after FROM.
        let pattern = #"(?i)\bfrom\s+([A-Za-z_][A-Za-z0-9_]*)\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: query, range: NSRange(query.startIndex..., in: query)),
              match.numberOfRanges >= 2,
              let tableRange = Range(match.range(at: 1), in: query) else { return nil }
        let table = String(query[tableRange])
        guard isValidTableName(table) else { return nil }
        // Make sure there's only one FROM occurrence (no implicit join via comma + FROM).
        let secondMatch = regex.firstMatch(in: query,
            range: NSRange(query.index(after: tableRange.upperBound)..., in: query))
        guard secondMatch == nil else { return nil }
        return try? dbQueue.read { db in
            try Row.fetchAll(db, sql: query).map { row in
                var dict: [String: Any] = [:]
                for col in row.columnNames { dict[col] = row[col] }
                return dict
            }
        }
    }

    // MARK: - English Suggestions

    func getEnglishSuggestions(_ word: String) -> [String]? {
        guard !checkDBConnection() else { return nil }
        // Note: tableExists() cannot be called from within a dbQueue block (reentrancy).
        guard tableExists("dictionary") else { return [] }
        return try? dbQueue.read { db in
            // The table of lime.db, with the same query as on Android. Only LIME up to 6.1.15 had a search index.
            if try db.columns(in: "dictionary").contains(where: { $0.name == "score" }) {
                let prefix = word.lowercased()
                guard !prefix.isEmpty else { return [] }
                return try String.fetchAll(db, sql: """
                    SELECT word FROM dictionary WHERE word >= ? AND word < ? AND word <> ?
                    ORDER BY score DESC, basescore DESC, word ASC LIMIT 20
                    """, arguments: [prefix, prefix + "\u{10FFFF}", prefix])
            }
            let sql = "SELECT word FROM dictionary WHERE word MATCH ? ORDER BY word ASC LIMIT 20"
            return try String.fetchAll(db, sql: sql, arguments: ["\(word)*"])
        }
    }

    // MARK: - Emoji of lime-core

    // The emoji come from lime-core. See LIME7.md. lime.db has only the uses of the user.

    private static let emojiLock = NSLock()
    /// Each new use and each new file. `LimeEmoji` then gets the uses again.
    private static var emojiChanges = 0
    /// What `LimeEmoji` has. In the tests, one process has several databases.
    private static var knownEmoji: (database: ObjectIdentifier, changes: Int)?

    private static func emojiChanged() {
        emojiLock.withLock { emojiChanges += 1 }
    }

    /// lime-core with the present uses, or nil if it does not work. Then LIME shows no emoji.
    private func coreEmoji() -> LimeEmoji? {
        guard let core = LimeEmoji.shared else { return nil }
        let known = LimeDB.emojiLock.withLock { (LimeDB.knownEmoji, LimeDB.emojiChanges) }
        if let last = known.0, last == (ObjectIdentifier(self), known.1) { return core }
        // Outside of the lock, because the database can be closed for a moment. Without it, the search goes on with the uses that
        // lime-core has. An old database has no such table before the first use.
        guard let rows = try? dbQueue.read({ db in
            try db.tableExists(LimeDB.EMOJI_TABLE_USER)
                ? Row.fetchAll(db, sql: "SELECT value, last_used FROM \(LimeDB.EMOJI_TABLE_USER) WHERE last_used IS NOT NULL") : []
        }) else { return core }
        let used = rows.map { (emoji: $0["value"] as String? ?? "", lastUsed: $0["last_used"] as Int64? ?? 0) }
        LimeDB.emojiLock.withLock {
            // A use that came during this reading has a later number. Then these rows are old, and the next search reads again.
            guard LimeDB.emojiChanges == known.1 else { return }
            core.setUsed(used)
            LimeDB.knownEmoji = (ObjectIdentifier(self), known.1)
        }
        return core
    }

    /// For the fixed emoji of the panel, which do not come from a search
    static func canShowEmoji(_ emoji: String) -> Bool { LimeEmoji.canShow(emoji) }

    private static func emojiMappings(_ code: String, _ emoji: [String]?) -> [Mapping] {
        (emoji ?? []).map {
            Mapping(id: 0, code: code, word: $0, score: 0, baseScore: 0, recordType: Mapping.RecordType.emoji)
        }
    }

    // MARK: - Emoji (integrated main-db tables)

    // Emoji type constants (mirrors Android LIME.EMOJI_EN / EMOJI_TW / EMOJI_CN)
    static let EMOJI_EN = 1
    static let EMOJI_TW = 2
    static let EMOJI_CN = 3

    enum EmojiLocale {
        case en
        case tw
    }

    /// Legacy-compatible emoji lookup routed through the integrated emoji tables.
    func emojiConvert(_ source: String, _ emoji: Int) -> [Mapping] {
        switch emoji {
        case LimeDB.EMOJI_EN:
            return findEmojiForCandidate(source, locale: .en, limit: 8)
        case LimeDB.EMOJI_TW:
            return findEmojiForCandidate(source, locale: .tw, limit: 8)
        default:
            return []
        }
    }

    /// The emoji of the whole word come first, always. Those of its first character fill the rest.
    func findEmojiForCandidate(_ candidate: String, locale: EmojiLocale, limit: Int = 8) -> [Mapping] {
        LimeDB.emojiMappings(candidate, coreEmoji()?.candidates(candidate, limit: max(limit, 1)))
    }

    func searchEmoji(_ queryText: String, locale: EmojiLocale, limit: Int = 200) -> [Mapping] {
        LimeDB.emojiMappings(queryText, coreEmoji()?.panel(queryText, limit: max(limit, 1)))
    }

    func loadEmojiCategoryPages() -> [[Mapping]] {
        LimeEmoji.groups.map { LimeDB.emojiMappings("", LimeEmoji.shared?.group($0)) }
    }

    func loadRecentEmoji(limit: Int = 32) -> [Mapping] {
        LimeDB.emojiMappings("", coreEmoji()?.recent(limit: max(limit, 1)))
    }

    func recordEmojiUsage(_ value: String, timestampSeconds: Int64 = Int64(Date().timeIntervalSince1970)) {
        guard !value.isEmpty else { return }
        defer { LimeDB.emojiChanged() }
        try? dbQueue.write(.none) { db in
            // The other tables are only for a return to LIME 6, which fills them itself.
            try LimeDB.createEmojiUserTable(db)
            try db.execute(sql: """
                UPDATE \(LimeDB.EMOJI_TABLE_USER)
                SET last_used = ?, use_count = use_count + 1
                WHERE value = ?
            """, arguments: [timestampSeconds, value])
            let updated = db.changesCount
            if updated == 0 {
                try db.execute(sql: """
                    INSERT OR IGNORE INTO \(LimeDB.EMOJI_TABLE_USER) (value, last_used, use_count)
                    VALUES (?, ?, 1)
                """, arguments: [value, timestampSeconds])
            }
        }
    }

    private static func createEmojiTables(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE IF NOT EXISTS \(EMOJI_TABLE_DATA) (
                value TEXT PRIMARY KEY,
                cp TEXT NOT NULL,
                group_name TEXT NOT NULL,
                subgroup TEXT NOT NULL,
                sort_order INTEGER NOT NULL,
                name_en TEXT,
                name_tw TEXT,
                tags_en TEXT,
                tags_tw TEXT,
                version REAL NOT NULL
            )
        """)
        try db.execute(sql: "CREATE INDEX IF NOT EXISTS idx_emoji_group ON \(EMOJI_TABLE_DATA)(group_name, sort_order)")
        try LimeDB.dropEmojiFTSIfUnusable(db)
        if try !db.tableExists(EMOJI_TABLE_FTS) {
            do {
                try db.execute(sql: """
                    CREATE VIRTUAL TABLE \(EMOJI_TABLE_FTS) USING fts5(
                        name_en, name_tw, tags_en, tags_tw,
                        content='\(EMOJI_TABLE_DATA)', content_rowid='rowid',
                        tokenize='unicode61 remove_diacritics 1'
                    )
                """)
            } catch {
                try LimeDB.dropEmojiFTSIfPresent(db)
                try db.execute(sql: """
                    CREATE VIRTUAL TABLE \(EMOJI_TABLE_FTS) USING fts4(
                        name_en, name_tw, tags_en, tags_tw,
                        tokenize=unicode61 "remove_diacritics=1",
                        content=\(EMOJI_TABLE_DATA)
                    )
                """)
            }
        }
        try createEmojiUserTable(db)
    }

    private static func createEmojiUserTable(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE IF NOT EXISTS \(EMOJI_TABLE_USER) (
                value TEXT PRIMARY KEY REFERENCES \(EMOJI_TABLE_DATA)(value),
                last_used INTEGER,
                use_count INTEGER NOT NULL DEFAULT 0
            )
        """)
    }

    private static func dropEmojiFTSIfUnusable(_ db: Database) throws {
        guard try db.tableExists(EMOJI_TABLE_FTS) else { return }
        let createSQL = try String.fetchOne(db, sql: """
            SELECT sql FROM sqlite_schema
            WHERE type = 'table' AND name = ?
        """, arguments: [EMOJI_TABLE_FTS]) ?? ""
        let normalizedSQL = createSQL.lowercased()
        guard normalizedSQL.contains("virtual table") &&
              (normalizedSQL.contains("using fts4") || normalizedSQL.contains("using fts5")) else {
            try LimeDB.dropEmojiFTSIfPresent(db)
            return
        }
        do {
            _ = try Int.fetchOne(db, sql: "SELECT 1 FROM \(EMOJI_TABLE_FTS) LIMIT 1")
        } catch {
            try LimeDB.dropEmojiFTSIfPresent(db)
        }
    }

    private static func dropEmojiFTSIfPresent(_ db: Database) throws {
        do {
            try db.execute(sql: "DROP TABLE IF EXISTS \(EMOJI_TABLE_FTS)")
        } catch {
            try LimeDB.removeEmojiFTSSchemaEntries(db)
        }
    }

    private static func removeEmojiFTSSchemaEntries(_ db: Database) throws {
        let schemaVersion = try Int.fetchOne(db, sql: "PRAGMA schema_version") ?? 0
        try db.execute(sql: "PRAGMA writable_schema = ON")
        do {
            try db.execute(sql: """
                DELETE FROM sqlite_schema
                WHERE tbl_name = ?
                   OR name = ?
                   OR name LIKE ?
            """, arguments: [
                EMOJI_TABLE_FTS,
                EMOJI_TABLE_FTS,
                "\(EMOJI_TABLE_FTS)_%"
            ])
            try db.execute(sql: "PRAGMA schema_version = \(schemaVersion + 1)")
            try db.execute(sql: "PRAGMA writable_schema = OFF")
        } catch {
            try? db.execute(sql: "PRAGMA writable_schema = OFF")
            throw error
        }
    }

    private static func ensureCj4Schema(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE IF NOT EXISTS cj4 (
                _id INTEGER primary key autoincrement,
                code text,
                code3r text,
                word text,
                related text,
                score integer,
                'basescore' type integer
            )
        """)
        try db.execute(sql: "CREATE INDEX IF NOT EXISTS cj4_idx_code ON cj4 (code)")
        try db.execute(sql: "DELETE FROM keyboard WHERE code = ?", arguments: ["cj4"])
    }

    /// feat#159: mirrors ensureCj4Schema — tricode.limedb (三碼) never imports the mapping
    /// table itself, so this seeds the empty `tricode` table (and its code index) in code
    /// on every DB open, so existing installs pick it up too.
    private static func ensureTricodeSchema(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE IF NOT EXISTS tricode (
                _id INTEGER primary key autoincrement,
                code text,
                code3r text,
                word text,
                related text,
                score integer,
                'basescore' type integer
            )
        """)
        try db.execute(sql: "CREATE INDEX IF NOT EXISTS tricode_idx_code ON tricode (code)")
    }

    /// feat#N02: seed the computer-numpad keyboard into the global keyboard list if absent,
    /// so every IM's keyboard picker can choose it (it loads the computer_simple layout —
    /// phone_simple with 7 8 9 on top). Insert-if-absent only: this helper is the sole
    /// writer of the computernum row, so a present row is by definition correct and is left
    /// untouched (a user-chosen assignment is never overwritten). The same on Android.
    private static func ensureComputerNumKeyboard(_ db: Database) throws {
        let exists = (try Int.fetchOne(db,
            sql: "SELECT COUNT(*) FROM keyboard WHERE code = 'computernum'") ?? 0) > 0
        guard !exists else { return }
        try db.execute(sql: """
            INSERT INTO keyboard (code, name, desc, type, image,
                imkb, imshiftkb, engkb, engshiftkb,
                symbolkb, symbolshiftkb, defaultkb, defaultshiftkb,
                extendedkb, extendedshiftkb, disable)
            VALUES ('computernum', '電腦數字', '電腦數字鍵盤', 'phone', 'phone_simple_preview',
                'computer_simple', 'computer_simple', 'lime', 'lime_shift',
                'symbols', 'symbols_shift', '', '', '', '', 0)
        """)
    }

    private static func ensureCangjieSemicolonKeyboards(_ db: Database) throws {
        try insertKeyboardIfAbsent(db,
            code: "cj_semi",
            name: "倉頡分號",
            desc: "倉頡分號鍵盤",
            image: "cj_keyboard_preview",
            imkb: "lime_cj_semi",
            imshiftkb: "lime_cj_semi_shift",
            engkb: "lime",
            engshiftkb: "lime_shift",
            defaultkb: "lime_cj_semi",
            defaultshiftkb: "lime_cj_semi_shift",
            extendedkb: "lime_cj_number_semi",
            extendedshiftkb: "lime_cj_number_semi_shift")
        try insertKeyboardIfAbsent(db,
            code: "cj_num_semi",
            name: "倉頡數字分號",
            desc: "倉頡數字分號鍵盤",
            image: "cj_keyboard_preview",
            imkb: "lime_cj_number_semi",
            imshiftkb: "lime_cj_number_semi_shift",
            engkb: "lime_number",
            engshiftkb: "lime_number_shift",
            defaultkb: "lime_cj_number_semi",
            defaultshiftkb: "lime_cj_number_semi_shift",
            extendedkb: "",
            extendedshiftkb: "")
    }

    /// feat#159: seed the limenumsym2 keyboard (三碼/tricode) into the global keyboard list
    /// if absent. tricode.limedb never imports the keyboard table (LIMEDB_SPEC.md), so this
    /// seeds it in code, mirroring ensureComputerNumKeyboard, so it also appears on existing
    /// installs. Column values match Android's ensureLimeNumSym2Keyboard (LimeDB.java).
    private static func ensureLimeNumSym2Keyboard(_ db: Database) throws {
        try insertKeyboardIfAbsent(db,
            code: "limenumsym2",
            name: "LIMENUMSYM2",
            desc: "LIME+數字符號鍵盤2",
            image: "lime_number_symbol_keyboard_priview",
            imkb: "lime_num_sym2",
            imshiftkb: "lime_num_sym2_shift",
            engkb: "lime_english_number",
            engshiftkb: "lime_english_shift",
            defaultkb: "",
            defaultshiftkb: "",
            extendedkb: "",
            extendedshiftkb: "")
    }

    private static func insertKeyboardIfAbsent(_ db: Database,
                                               code: String,
                                               name: String,
                                               desc: String,
                                               image: String,
                                               imkb: String,
                                               imshiftkb: String,
                                               engkb: String,
                                               engshiftkb: String,
                                               defaultkb: String,
                                               defaultshiftkb: String,
                                               extendedkb: String,
                                               extendedshiftkb: String) throws {
        let exists = (try Int.fetchOne(db,
            sql: "SELECT COUNT(*) FROM keyboard WHERE code = ?",
            arguments: [code]) ?? 0) > 0
        guard !exists else { return }
        try db.execute(sql: """
            INSERT INTO keyboard (code, name, desc, type, image,
                imkb, imshiftkb, engkb, engshiftkb,
                symbolkb, symbolshiftkb, defaultkb, defaultshiftkb,
                extendedkb, extendedshiftkb, disable)
            VALUES (?, ?, ?, 'phone', ?,
                ?, ?, ?, ?,
                'symbols', 'symbols_shift', ?, ?,
                ?, ?, 0)
        """, arguments: [
            code, name, desc, image,
            imkb, imshiftkb, engkb, engshiftkb,
            defaultkb, defaultshiftkb,
            extendedkb, extendedshiftkb
        ])
    }

    /// LIME DB 105 goal 1: known standard table → default `imkeys`/`imkeynames` map.
    /// Mirrors the switch in `applyDefaultMetadataForStandardIM`, sourced from the SAME
    /// constants (prep task) so the restore-backfill default equals the import default
    /// byte-for-byte. `array10` / `custom` / `pinyin` / imported user tables are
    /// intentionally excluded — array10 has no keyname conversion by design (only
    /// ARRAY10_KEY exists, there is no ARRAY10_CHAR) and the others have no built-in map.
    private static func standardIMKeyDefaults(for table: String) -> (imkeys: String, imkeynames: String)? {
        switch table {
        case "dayi":
            return (DAYI_KEY, DAYI_CHAR)
        case "cj", "cj4", "cj5", "ecj", "scj":
            return (CJ_KEY, CJ_CHAR)
        case "array":
            return (ARRAY_IMKEYS, ARRAY_IMKEYNAMES)
        case "ez":
            return (EZ_KEY, EZ_CHAR)
        case "phonetic":
            return (BPMF_IMKEYS, BPMF_IMKEYNAMES)
        default:
            return nil
        }
    }

    private static let STANDARD_IM_TABLES = ["dayi", "cj", "cj4", "cj5", "ecj", "scj", "array", "ez", "phonetic"]

    /// LIME DB 105 goal 1: backfill `imkeys`/`imkeynames` for every known standard table
    /// that exists and has at least one mapping row, when the `im` table is missing a
    /// non-empty row for that title. Writes via the passed `db` handle ONLY — never
    /// `setImConfig`/`applyDefaultMetadataForStandardIM` (both open their own
    /// `dbQueue.write`; this runs inside the write block of the migration, and
    /// GRDB `write` is non-reentrant, so a nested write would deadlock).
    /// Never overwrites an existing non-empty value — user-customised or imported
    /// values always win; this only fills the empty/absent case.
    private static func ensureStandardIMKeyMetadata(_ db: Database) throws {
        for table in STANDARD_IM_TABLES {
            try ensureStandardIMKeyMetadata(db, table: table)
        }
    }

    /// Single-table variant of `ensureStandardIMKeyMetadata(_:)` above, reused by the
    /// IM-load-time fallback (`LimeDB.ensureStandardIMKeyMetadata(forTable:)`), which opens
    /// its own write and is safe to call outside of the migration.
    private static func ensureStandardIMKeyMetadata(_ db: Database, table: String) throws {
        guard let defaults = standardIMKeyDefaults(for: table) else { return }
        let tableExists = (try Int.fetchOne(db,
            sql: "SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name=?",
            arguments: [table]) ?? 0) > 0
        guard tableExists else { return }
        let hasMappingRows = (try Int.fetchOne(db,
            sql: "SELECT EXISTS(SELECT 1 FROM \(table))") ?? 0) > 0
        guard hasMappingRows else { return }

        try ensureImKeyMetadataRow(db, table: table, title: "imkeys", defaultValue: defaults.imkeys)
        try ensureImKeyMetadataRow(db, table: table, title: "imkeynames", defaultValue: defaults.imkeynames)
    }

    /// Writes `defaultValue` into `im(code=table, title=title)` only when no non-empty
    /// row already exists for that title (NULL/empty treated as absent). Delete-then-insert
    /// mirrors `setImConfig`'s pattern so a stray empty row left behind by an old import
    /// doesn't accumulate duplicates across repeated ensure calls.
    private static func ensureImKeyMetadataRow(_ db: Database, table: String, title: String,
                                                defaultValue: String) throws {
        let existing = try String.fetchOne(db,
            sql: "SELECT desc FROM im WHERE code = ? AND title = ?",
            arguments: [table, title])
        if let existing = existing, !existing.isEmpty { return }
        try db.execute(sql: "DELETE FROM im WHERE code = ? AND title = ?", arguments: [table, title])
        try db.execute(sql: "INSERT INTO im (code, title, desc) VALUES (?, ?, ?)",
                       arguments: [table, title, defaultValue])
    }

    func databaseVersionForTest() throws -> Int {
        try dbQueue.read { db in
            try Int.fetchOne(db, sql: "PRAGMA user_version") ?? 0
        }
    }

    func emojiUserCountForTest(value: String) throws -> Int {
        try dbQueue.read { db in
            try Int.fetchOne(db,
                sql: "SELECT use_count FROM \(LimeDB.EMOJI_TABLE_USER) WHERE value = ?",
                arguments: [value]) ?? 0
        }
    }

    func hanConvert(_ input: String, _ hanOption: Int) -> String { LimeDB.hanConvert(input, hanOption) }

    /// The keyboard calls it for each picked word. lime-core converts whole words, the same on Android.
    /// hanOption: 0 = no conversion, 1 = Traditional→Simplified, 2 = Simplified→Traditional.
    static func hanConvert(_ input: String, _ hanOption: Int) -> String {
        LimeText.convert(input, hanOption)
    }

    /// The numbers of the present import. lime-core calculates them from the language model, so each needs memory only for a short time.
    private var characterScores: LimeScores?

    /// A number for a word that a .cin or .lime file has without one: how often the language model has seen the character. A word of
    /// several characters gets 1. Without a model, a character gets 0. Only the thread of an import calls it.
    func getBaseScore(_ input: String) -> Int {
        guard !input.isEmpty else { return 0 }
        guard input.unicodeScalars.count == 1 else { return 1 }
        // The live database has no model before the first start.
        if characterScores == nil, let url = SuppliedDatabase.url, SuppliedDatabase.hasModel { characterScores = LimeScores(database: url) }
        return characterScores?.score(input) ?? 0
    }

    // MARK: - Rename Table

    func renameTableName(_ source: String, _ target: String) {
        guard !checkDBConnection() else { return }
        try? dbQueue.write { db in
            try db.execute(sql: "ALTER TABLE \(source) RENAME TO \(target)")
        }
    }

    // MARK: - Backup via ATTACH DATABASE

    /// Returns true if the file has all rows. It waits if the database is being replaced.
    @discardableResult
    func prepareBackup(targetFile: URL, tableNames: [String], includeRelated: Bool) -> Bool {
        guard !checkDBConnection() else { return false }
        let pairs = includeRelated && keepsPairsInCore ? pairsOfUser() : nil
        holdDBConnection()
        defer { unHoldDBConnection() }
        do {
            try dbQueue.writeWithoutTransaction { db in
                try db.execute(sql: "ATTACH DATABASE ? AS sourceDB", arguments: [targetFile.path])
                // Not inside the transaction: SQLite refuses it there, and then the next export cannot attach its file.
                defer { try? db.execute(sql: "DETACH DATABASE sourceDB") }
                try db.inTransaction(.immediate) {
                    try copyIntoSourceDB(tableNames: tableNames, includeRelated: includeRelated, pairs: pairs, db: db)
                    return .commit
                }
            }
            return true
        } catch {
            NSLog("LimeDB: the export is not complete: \(error)")
            return false
        }
    }

    private func copyIntoSourceDB(tableNames: [String], includeRelated: Bool, pairs: [LimePairs.Pair]?, db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE IF NOT EXISTS sourceDB.custom (
                _id       INTEGER PRIMARY KEY AUTOINCREMENT,
                code      TEXT,
                code3r    TEXT,
                word      TEXT,
                related   TEXT,
                score     INTEGER DEFAULT 0,
                basescore INTEGER DEFAULT 0
            )
        """)
        try db.execute(sql: """
            CREATE TABLE IF NOT EXISTS sourceDB.im (
                _id        INTEGER PRIMARY KEY AUTOINCREMENT,
                code       TEXT,
                title      TEXT,
                desc       TEXT,
                keyboard   TEXT,
                disable    BOOLEAN,
                selkey     TEXT,
                endkey     TEXT,
                spacestyle TEXT
            )
        """)
        try db.execute(sql: """
            CREATE TABLE IF NOT EXISTS sourceDB.related (
                _id       INTEGER PRIMARY KEY AUTOINCREMENT,
                pword     TEXT,
                cword     TEXT,
                basescore INTEGER DEFAULT 0,
                score     INTEGER DEFAULT 0
            )
        """)
        for t in tableNames where isValidTableName(t) {
            let cols = try Row.fetchAll(db, sql: "PRAGMA table_info(\(t))").map {
                $0["name"] as String? ?? ""
            }
            guard cols.contains("code"), cols.contains("word") else { continue }
            let scoreExpr = cols.contains("score") ? "COALESCE(score, 0)" : "0"
            let baseScoreExpr = cols.contains("basescore") ? "COALESCE(basescore, 0)" : "0"
            let code3rExpr = cols.contains("code3r") ? "code3r" : "NULL"
            let relatedExpr = cols.contains("related") ? "related" : "NULL"
            try db.execute(sql: """
                INSERT INTO sourceDB.custom (code, code3r, word, related, score, basescore)
                SELECT code, \(code3rExpr), word, \(relatedExpr), \(scoreExpr), \(baseScoreExpr)
                FROM \(t)
                WHERE code IS NOT NULL AND word IS NOT NULL
                ORDER BY rowid
            """)
        }
        for t in tableNames where isValidTableName(t) {
            try db.execute(sql: """
                INSERT INTO sourceDB.im (code, title, desc, keyboard, disable, selkey, endkey, spacestyle)
                SELECT code, title, desc, keyboard, disable, selkey, endkey, spacestyle
                FROM im
                WHERE code = ?
            """, arguments: [t])
        }
        if includeRelated, let pairs {
            // The form of LIME 6, so each version of LIME can import it.
            let insert = try db.makeStatement(sql: "INSERT INTO sourceDB.related (pword, cword, basescore, score) VALUES (?, ?, 0, ?)")
            for pair in pairs { try insert.execute(arguments: [pair.first, pair.second, pair.uses]) }
        } else if includeRelated {
            try db.execute(sql: """
                INSERT INTO sourceDB.related (pword, cword, basescore, score)
                SELECT pword, cword, COALESCE(basescore, 0), COALESCE(score, 0)
                FROM related
            """)
        }
    }

    func prepareBackupDb(_ sourcedbfile: String, _ sourcetable: String) {
        prepareBackup(targetFile: URL(fileURLWithPath: sourcedbfile),
                      tableNames: [sourcetable], includeRelated: false)
    }

    func prepareBackupRelatedDb(_ sourcedbfile: String) {
        prepareBackup(targetFile: URL(fileURLWithPath: sourcedbfile),
                      tableNames: [], includeRelated: true)
    }

    private func tableColumns(_ db: Database, schemaName: String? = nil, tableName: String) throws -> Set<String> {
        let sql: String
        if let schemaName {
            sql = "PRAGMA \(schemaName).table_info(\(tableName))"
        } else {
            sql = "PRAGMA table_info(\(tableName))"
        }
        let rows = try Row.fetchAll(db, sql: sql)
        return Set(rows.map { $0["name"] as String? ?? "" })
    }

    private func importMappingRowsFromAttachedSource(_ db: Database,
                                                     targetTable: String,
                                                     sourceTable: String) throws {
        let targetCols = try tableColumns(db, tableName: targetTable)
        let sourceCols = try tableColumns(db, schemaName: "sourceDB", tableName: sourceTable)
        guard targetCols.contains("code"),
              targetCols.contains("word"),
              sourceCols.contains("code"),
              sourceCols.contains("word") else { return }

        var insertCols: [String] = ["code", "word"]
        var selectExprs: [String] = ["code", "word"]
        if targetCols.contains("score") {
            insertCols.append("score")
            selectExprs.append(sourceCols.contains("score") ? "COALESCE(score, 0)" : "0")
        }
        if targetCols.contains("basescore") {
            insertCols.append("basescore")
            selectExprs.append(sourceCols.contains("basescore") ? "COALESCE(basescore, 0)" : "0")
        }
        if targetCols.contains("code3r") && sourceCols.contains("code3r") {
            insertCols.append("code3r")
            selectExprs.append("code3r")
        }
        if targetCols.contains("related") {
            insertCols.append("related")
            selectExprs.append(sourceCols.contains("related") ? "related" : "NULL")
        }

        try db.execute(sql: """
            INSERT INTO \(targetTable) (\(insertCols.joined(separator: ", ")))
            SELECT \(selectExprs.joined(separator: ", "))
            FROM sourceDB.\(sourceTable)
            WHERE code IS NOT NULL AND word IS NOT NULL
            ORDER BY rowid
        """)
    }

    func importDb(sourceFile: URL, tableNames: [String], overwriteExisting: Bool, includeRelated: Bool) {
        guard !checkDBConnection() else { return }
        guard FileManager.default.fileExists(atPath: sourceFile.path) else { return }
        let valid = tableNames.filter { isValidTableName($0) }
        if valid.isEmpty && !includeRelated { return }
        let removed = includeRelated ? removedPairs() : []
        defer { allowImported(removed) } // After the end of the hold
        if overwriteExisting {
            for t in valid { clearTable(t) }
            if includeRelated { clearTable("related") }
        }
        holdDBConnection()
        defer { unHoldDBConnection() }
        try? dbQueue.writeWithoutTransaction { db in
            try db.execute(sql: "ATTACH DATABASE ? AS sourceDB", arguments: [sourceFile.path])
            defer { try? db.execute(sql: "DETACH DATABASE sourceDB") } // Not inside the transaction: SQLite refuses it there.
            try db.inTransaction(.immediate) {
                try importFromSourceDB(valid, includeRelated: includeRelated, db: db)
                return .commit
            }
        }
        createCodeIndexes(valid)
    }

    private func importFromSourceDB(_ valid: [String], includeRelated: Bool, db: Database) throws {
        for t in valid {
            // Try backup format (custom table) first, fall back to direct
            let hasCustom = (try? Row.fetchOne(db,
                sql: "SELECT name FROM sourceDB.sqlite_master WHERE type='table' AND name='custom'")) != nil
            if hasCustom {
                try? importMappingRowsFromAttachedSource(db, targetTable: t, sourceTable: "custom")
            } else {
                try? importMappingRowsFromAttachedSource(db, targetTable: t, sourceTable: t)
            }
        }
        let hasImTable = ((try? Int.fetchOne(db,
            sql: "SELECT COUNT(*) FROM sourceDB.sqlite_master WHERE type='table' AND name='im'")) ?? 0) > 0
        if hasImTable && !valid.isEmpty {
            if valid.count == 1, let tableName = valid.first {
                try? db.execute(sql: "DELETE FROM im WHERE code = ?", arguments: [tableName])
                try? db.execute(sql: """
                    INSERT INTO im (code, title, desc, keyboard, disable, selkey, endkey, spacestyle)
                    SELECT ?, title, desc, keyboard, disable, selkey, endkey, spacestyle
                    FROM sourceDB.im
                """, arguments: [tableName])
            } else {
                try? db.execute(sql: """
                    DELETE FROM im
                    WHERE code IN (SELECT code FROM sourceDB.im)
                """)
                try? db.execute(sql: """
                    INSERT INTO im (code, title, desc, keyboard, disable, selkey, endkey, spacestyle)
                    SELECT code, title, desc, keyboard, disable, selkey, endkey, spacestyle
                    FROM sourceDB.im
                """)
            }
        }
        if includeRelated {
            let hasRelatedTable = ((try? Int.fetchOne(db,
                sql: "SELECT COUNT(*) FROM sourceDB.sqlite_master WHERE type='table' AND name='related'")) ?? 0) > 0
            if hasRelatedTable {
                try? db.execute(sql: """
                    INSERT INTO related (pword, cword, basescore, score)
                    SELECT pword, cword, COALESCE(basescore, 0), COALESCE(score, 0)
                    FROM sourceDB.related
                """)
            }
        }
    }

    /// Imports related words. Pairs that the user learned or added stay: those with a learned score, and
    /// those that are not in the list that comes with LIME. If this throws, nothing has changed.
    /// - Parameter sourceFile: A copy that LIME may open for writing
    func importDbRelated(_ sourceFile: URL) throws {
        guard !checkDBConnection() else { throw DBServerError.datasourceUnavailable }
        guard FileManager.default.fileExists(atPath: sourceFile.path) else {
            throw DBServerError.fileNotFound(sourceFile.path)
        }
        let removed = removedPairs()
        do {
            let source = try SyncDatabaseConnection(databaseURL: sourceFile)
            try source.read { sourceDB in
                let columns = Set(try Row.fetchAll(sourceDB, sql: "PRAGMA table_info(related)")
                    .map { ($0["name"] as String? ?? "").lowercased() })
                guard columns.isSuperset(of: ["pword", "cword"]),
                      try Bool.fetchOne(sourceDB, sql: """
                        SELECT EXISTS (SELECT 1 FROM related WHERE pword IS NOT NULL AND cword IS NOT NULL)
                        """) == true else {
                    throw DBServerError.invalidRelatedFile
                }
                do {
                    try DatabaseFile.checkIntact(sourceDB)
                } catch is DBServerError {
                    throw DBServerError.invalidRelatedFile
                }
                try dbQueue.write { try replaceRelated(from: sourceDB, columns: columns, db: $0) }
            }
        } catch let error as DatabaseError {
            if case .writeFailed = DatabaseFile.backupError(error) { throw DBServerError.writeFailed }
            throw DBServerError.invalidRelatedFile
        }
        allowImported(removed)
        resetCache()
    }

    private struct PresentPair {
        let first: String?
        let second: String?
        var learned: Int
        /// Usually one. A few released pairs are in the table two times.
        var numbers: [Int]
        /// Those of the numbers that LIME did not supply
        var ownNumbers: [Int]
        /// The numbers that LIME released for the pair. Only `updateSuppliedRelated` fills it.
        var released: [Int] = []
        var isInFile = false

        var isIncomplete: Bool { second?.isEmpty != false }
        /// The number of the user, or 0. The default table has a row without a second word: no edit.
        var edited: Int { isIncomplete ? 0 : max(ownNumbers.max() ?? 0, 0) }
        /// LIME gives 0 to a pair that it learned. For a pair with a released number, 0 is from the user.
        var isSetToZero: Bool { !ownNumbers.isEmpty && edited == 0 && !released.isEmpty }
        /// LIME supplied it, and the user never picked it.
        var isUnused: Bool { learned <= 0 && (ownNumbers.isEmpty || isIncomplete) }
    }

    /// The pairs of the present table by `relatedKey`, and their order
    private func presentRelated(_ db: Database) throws -> (pairs: [String: PresentPair], order: [String]) {
        var present: [String: PresentPair] = [:]
        var order: [String] = []
        let rows = try Row.fetchCursor(db, sql: """
            SELECT CAST(pword AS TEXT), CAST(cword AS TEXT), CAST(score AS INTEGER), CAST(basescore AS INTEGER)
            FROM related ORDER BY _id
            """)
        while let row = try rows.next() {
            let first = row[0] as String?, second = row[1] as String?
            let learned = row[2] as Int? ?? 0, number = row[3] as Int? ?? 0
            let name = Self.relatedKey(first, second)
            if present[name] == nil {
                present[name] = PresentPair(first: first, second: second, learned: learned,
                                            numbers: [], ownNumbers: [])
                order.append(name)
            }
            present[name]!.learned = max(present[name]!.learned, learned)
            present[name]!.numbers.append(number)
            present[name]!.ownNumbers.append(number)
        }
        return (present, order)
    }

    private static func relatedKey(_ first: String?, _ second: String?) -> String {
        "\(first ?? "")\t\(second ?? "")"
    }

    /// Hands the new related words to the keyboard, which has its own copy of the default words and publishes nothing.
    private func markRelatedReplaced(_ db: Database) throws {
        guard !tracksHotLearning else { return }
        try ensureColdIntentTables(db)
        let revision = try bumpTableRevision("related", db: db)
        try writeTableFence(table: "related", action: .replace, revision: revision, db: db)
        try deleteSupersededRowFences(table: "related", revision: revision, db: db)
    }

    // MARK: The new table of related words for a database that exists already

    /// The number of the supplied related table that a database has. Without one it is the first table, from 2015: a
    /// restored old backup says that too, so it gets the update again.
    static func suppliedRelatedVersion(_ db: Database) throws -> Int {
        guard try db.tableExists("supplied_version") else { return 1 }
        return try Int.fetchOne(db, sql: "SELECT version FROM supplied_version WHERE name = 'related'") ?? 1
    }

    static func setSuppliedRelatedVersion(_ version: Int, db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE IF NOT EXISTS supplied_version (name TEXT PRIMARY KEY, version INTEGER NOT NULL)
            """)
        try db.execute(sql: "INSERT OR REPLACE INTO supplied_version VALUES ('related', ?)", arguments: [version])
    }

    /// Gives the app's database the new table of related words, one time for each table that LIME releases (Android:
    /// `RelatedUpdate`). The pairs that LIME supplied and the user never picked go. Learned and added pairs stay, and
    /// a pair whose number the user changed keeps its place.
    ///
    /// It is one transaction, so a stop in the middle leaves the old table, and the next start begins again. The
    /// keyboard has its own database: it does not wait, and later it takes the table together with the words that it
    /// learned and the app does not have yet.
    /// - Parameters:
    ///   - source: a database with the new table and its number, usually the default database in the app
    ///   - beforeCommit: for tests
    /// - Returns: false if nothing was to do
    func updateSuppliedRelated(from source: URL, beforeCommit: () throws -> Void = {}) throws -> Bool {
        guard !tracksHotLearning, !checkDBConnection() else { return false }
        var configuration = Configuration()
        configuration.readonly = true
        let supplied = try DatabaseQueue(path: source.path, configuration: configuration)
        defer { try? supplied.close() }
        let version = try supplied.read(Self.suppliedRelatedVersion)
        guard try dbQueue.read(Self.suppliedRelatedVersion) < version else { return false }

        let table: [(first: String, second: String?, number: Int)] = try supplied.read { db in
            try Row.fetchAll(db, sql: "SELECT pword, cword, basescore FROM related WHERE pword IS NOT NULL ORDER BY rowid")
                .map { ($0[0], $0[1], $0[2] as Int? ?? 0) }
        }
        let released = try Self.releasedRelated()

        let isUpdated = try dbQueue.write { db in
            // An empty table gets the default words in another way.
            guard try Self.suppliedRelatedVersion(db) < version,
                  try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM related)") == true else { return false }
            let rows = try updatedRelated(table, released: released, db: db)
            try db.execute(sql: "DELETE FROM related")
            let insert = try db.makeStatement(sql: "INSERT INTO related (pword, cword, score, basescore) VALUES (?, ?, ?, ?)")
            for row in rows { try insert.execute(arguments: [row.first, row.second, row.learned, row.number]) }
            try Self.setSuppliedRelatedVersion(version, db: db)
            try markRelatedReplaced(db)
            try beforeCommit()
            return true
        }
        if isUpdated {
            resetCache()
        }
        return isUpdated
    }

    private typealias RelatedRow = (first: String?, second: String?, learned: Int, number: Int)

    /// All present pairs with one first word, and all new ones
    private struct RelatedGroup {
        var edited: [String] = []
        var old: [Int] = []
        var table: [Int] = []
        var others: [Int] = []
        var changes = false
    }

    private func updatedRelated(_ table: [(first: String, second: String?, number: Int)],
                                released: [(name: String, number: Int)], db: Database) throws -> [RelatedRow] {
        var (present, order) = try presentRelated(db)
        var newNumbers: [String: [Int]] = [:]
        for row in table {
            let name = Self.relatedKey(row.first, row.second)
            newNumbers[name, default: []].append(row.number)
            present[name]?.ownNumbers.removeAll { $0 == row.number }
        }
        for (name, number) in released {
            guard let pair = present[name], !pair.ownNumbers.isEmpty else { continue }
            // The list also has the numbers of the new table. They do not show what the user saw before.
            if newNumbers[name]?.contains(number) != true, pair.numbers != [number] {
                present[name]!.released.append(number)
            }
            present[name]!.ownNumbers.removeAll { $0 == number }
        }

        var groups: [String: RelatedGroup] = [:]
        for name in order {
            if let pair = present[name], pair.edited > 0 { groups[pair.first ?? "", default: .init()].edited.append(name) }
        }
        for name in order {
            guard let pair = present[name], groups[pair.first ?? ""] != nil else { continue }
            groups[pair.first ?? ""]!.old += pair.edited > 0 ? [pair.edited] : pair.numbers
            if pair.edited == 0, newNumbers[name] == nil, !pair.isUnused {
                groups[pair.first ?? ""]!.others += pair.numbers
            }
        }

        var result: [RelatedRow] = []
        for row in table {
            let name = Self.relatedKey(row.first, row.second)
            let pair = present[name]
            if let pair, pair.edited > 0 || pair.isSetToZero { continue }
            result.append((row.first, row.second, max(pair?.learned ?? 0, 0), row.number))
            present[name]?.isInFile = true
            guard groups[row.first] != nil else { continue }
            groups[row.first]!.table.append(row.number)
            // If no other pair changes, the number of the user already has the scale of this table.
            if pair.map({ Set($0.numbers) }) != Set(newNumbers[name] ?? []) { groups[row.first]!.changes = true }
        }
        for group in groups.values {
            let edits = group.edited.map { name in
                RelatedPlaces.Edit(old: present[name]!.edited, released: present[name]!.released,
                                   new: newNumbers[name] ?? [])
            }
            if group.changes {
                RelatedPlaces.place(edits, old: group.old, table: group.table, others: group.others)
            }
            for (name, edit) in zip(group.edited, edits) {
                let pair = present[name]!
                result.append((pair.first, pair.second, pair.learned, group.changes ? edit.number : pair.edited))
                present[name]!.isInFile = true
            }
        }
        for name in order {
            guard let pair = present[name], !pair.isInFile, !pair.isUnused else { continue }
            for number in pair.numbers { result.append((pair.first, pair.second, pair.learned, number)) }
        }
        return result
    }

    /// The numbers of all related pairs that LIME released since 2015 (Android: `R.raw.related_released`). Each line
    /// has the first word, the second word and the number. Only the app has this file.
    static func releasedRelated() throws -> [(name: String, number: Int)] {
        guard let url = Bundle.main.url(forResource: "related_released", withExtension: "bin") else { return [] }
        return try unzippedRelatedReleased(url).split(separator: UInt8(ascii: "\n")).compactMap { line in
            guard let tab = line.lastIndex(of: UInt8(ascii: "\t")),
                  let number = Int(String(decoding: line[(tab + 1)...], as: UTF8.self)) else { return nil }
            return (String(decoding: line[..<tab], as: UTF8.self), number)
        }
    }

    static func unzippedRelatedReleased(_ url: URL) throws -> Data {
        let file = try Data(contentsOf: url)
        // gzip without optional fields: 10 bytes before the data and 8 bytes behind it
        guard file.count > 18, file.starts(with: [0x1f, 0x8b, 8, 0]) else { throw CocoaError(.fileReadCorruptFile) }
        return try (file.subdata(in: 10..<file.count - 8) as NSData).decompressed(using: .zlib) as Data
    }

    private func replaceRelated(from sourceDB: Database, columns: Set<String>, db: Database) throws {
        // GRDB stops the app if a value has an unexpected type, so everything from a file is cast.
        let key = Self.relatedKey
        var (present, order) = try presentRelated(db)
        // The default words say which table they are. A file of the user does not.
        let version = try Self.suppliedRelatedVersion(sourceDB)
        if present.isEmpty, version > 1 { try Self.setSuppliedRelatedVersion(version, db: db) }

        // The words that come with LIME. The keyboard imports only into an empty table and needs no list.
        if !present.isEmpty, let bundledURL = SuppliedDatabase.url {
            var config = Configuration()
            config.readonly = true
            let bundled = try DatabaseQueue(path: bundledURL.path, configuration: config)
            try bundled.read { bundledDB in
                let columns = try String.fetchAll(bundledDB, sql: "SELECT lower(name) FROM pragma_table_info('related')")
                let rows = try Row.fetchCursor(bundledDB, sql: """
                    SELECT pword, cword, \(DatabaseFile.relatedScores(Set(columns)).supplied) FROM related
                    """)
                while let row = try rows.next() {
                    let number = row[2] as Int? ?? 0
                    present[key(row[0], row[1])]?.ownNumbers.removeAll { $0 == number }
                }
            }
            try bundled.close()
            for (name, number) in try Self.releasedRelated() {
                present[name]?.ownNumbers.removeAll { $0 == number }
            }
        }

        try db.execute(sql: "DELETE FROM related")
        let insert = try db.makeStatement(sql: "INSERT INTO related (pword, cword, score, basescore) VALUES (?, ?, ?, ?)")
        let scores = DatabaseFile.relatedScores(columns)
        let source = try Row.fetchCursor(sourceDB, sql: """
            SELECT CAST(pword AS TEXT), CAST(cword AS TEXT),
                   CAST(\(scores.learned) AS INTEGER), CAST(\(scores.supplied) AS INTEGER)
            FROM related WHERE pword IS NOT NULL ORDER BY rowid
            """)
        while let row = try source.next() {
            let first = row[0] as String?, second = row[1] as String?
            let name = key(first, second)
            let learned = max(row[2] as Int? ?? 0, present[name]?.learned ?? 0)
            present[name]?.isInFile = true
            try insert.execute(arguments: [first, second, learned, row[3] as Int? ?? 0])
        }
        for name in order {
            guard let pair = present[name], !pair.isInFile,
                  pair.learned > 0 || (!pair.ownNumbers.isEmpty && pair.second?.isEmpty == false) else { continue }
            for number in pair.numbers {
                try insert.execute(arguments: [pair.first, pair.second, pair.learned, number])
            }
        }

        try FirstStart.runAgain(in: db)

        try markRelatedReplaced(db)
    }

    // MARK: - Ensure mapping table exists

    /// Creates the standard (code, word, score, basescore, code3r) mapping table if missing.
    /// The bundled lime.db ships with all mapping tables as empty shells, but a freshly
    /// created App Group DB only has im/related/keyboard/custom from migrate(), so an
    /// import targeting e.g. "dayi" hits "no such table: dayi" on the leading DELETE/INSERT.
    /// Also covers per-IM `_user` tables (same schema).
    private func ensureMappingTable(_ tableName: String) throws {
        guard isValidTableName(tableName) else {
            throw LimeDBError.invalidTableName(tableName)
        }
        try dbQueue.write { db in
            try ensureMappingTable(tableName, db: db)
        }
    }

    private func ensureMappingTable(_ tableName: String, db: Database) throws {
        guard isValidTableName(tableName) else {
            throw LimeDBError.invalidTableName(tableName)
        }
        try db.execute(sql: """
            CREATE TABLE IF NOT EXISTS \(tableName) (
                _id       INTEGER PRIMARY KEY AUTOINCREMENT,
                code      TEXT,
                word      TEXT,
                score     INTEGER DEFAULT 0,
                basescore INTEGER DEFAULT 0,
                code3r    TEXT
            )
        """)
    }

    /// The shipped database has these tables without an index, so every search read all their rows.
    static let tablesShippedWithoutIndex = ["cj5", "ecj", "wb"]

    /// Creates the missing indexes for a search by code. The order of the candidates does not depend on them: every
    /// search ends its order with `_id`. The tables have indexes with different names, so this looks at the columns.
    static func ensureCodeIndexes(_ table: String, in db: Database) throws {
        let columns = try Row.fetchAll(db, sql: "PRAGMA main.table_info(\"\(table)\")").compactMap { $0["name"] as String? }
        let indexed = try Row.fetchAll(db, sql: "PRAGMA main.index_list(\"\(table)\")").compactMap { index -> String? in
            guard let name = index["name"] as String? else { return nil }
            return try Row.fetchOne(db, sql: "PRAGMA main.index_info(\"\(name)\")")?["name"]
        }
        // Only phonetic is searched without tones.
        for column in table == "phonetic" ? ["code", "code3r"] : ["code"]
        where columns.contains(column) && !indexed.contains(column) {
            try db.execute(sql: "CREATE INDEX IF NOT EXISTS main.\"\(table)_idx_\(column)\" ON \"\(table)\" (\(column))")
        }
    }

    /// For databases that exist already. It writes, so the keyboard must not call it when it opens.
    func createMissingCodeIndexes() {
        guard !checkDBConnection() else { return }
        createCodeIndexes(LimeDB.tablesShippedWithoutIndex)
    }

    /// An import calls this after its rows are saved, never in its transaction: if the storage has no room for the
    /// index, SQLite takes back the whole transaction. A search works without the index too, so an error is only logged.
    private func createCodeIndexes(_ tables: [String]) {
        for table in tables {
            do {
                try dbQueue.write(.none) { try LimeDB.ensureCodeIndexes(table, in: $0) }
            } catch {
                NSLog("LimeDB: creating the index of \(table) failed: \(error)")
            }
        }
    }

    // MARK: - Import: separate-connection copy (was ATTACH DATABASE)

    func importFromAttachedDB(sourcePath: String, tableName: String) throws {
        guard isValidTableName(tableName) else { throw LimeDBError.invalidTableName(tableName) }
        try ensureMappingTable(tableName)
        // Open source as a separate read-only DatabaseQueue instead of using ATTACH DATABASE.
        // GRDB caches compiled statements that reference "src.*"; SQLite refuses DETACH while
        // those statements are live (even after execution), producing "database src is locked".
        // A separate connection avoids the issue entirely.
        var srcConfig = Configuration()
        srcConfig.readonly = true
        let srcQueue = try DatabaseQueue(path: sourcePath, configuration: srcConfig)

        // Mirror Android importDb: cloud .limedb files store data in a "custom" table
        // (backup/export format). Fall back to tableName when custom is absent.
        let srcTableName: String = try srcQueue.read { db in
            try db.tableExists("custom") ? "custom" : tableName
        }

        // Detect available columns in the source table
        let srcCols = try srcQueue.read { db in
            try Row.fetchAll(db, sql: "PRAGMA table_info(\(srcTableName))").map { $0["name"] as String? ?? "" }
        }
        let hasCode3r    = srcCols.contains("code3r")
        let hasBasescore = srcCols.contains("basescore")

        var selCols = ["code", "word", "COALESCE(score, 0) AS score"]
        var insCols = ["code", "word", "score"]
        if hasBasescore { selCols.append("COALESCE(basescore, 0) AS basescore"); insCols.append("basescore") }
        if hasCode3r   { selCols.append("code3r");  insCols.append("code3r") }

        // Fetch source rows into memory (array10 ≈ 32 K rows, ~1–2 MB — acceptable)
        let srcRows = try srcQueue.read { db in
            try Row.fetchAll(db, sql: """
                SELECT \(selCols.joined(separator: ", "))
                FROM \(srcTableName)
                WHERE code IS NOT NULL AND word IS NOT NULL
                ORDER BY rowid
            """)
        }

        // Also merge the cloud DB's `im` table kv rows for this IM, when present.
        // This is the authoritative source of the IM↔keyboard mapping (e.g. Pinyin's
        // `keyboard=limenum` row). Mirrors Android `LimeDB.importDb`'s
        // `INSERT INTO im SELECT … FROM sourceDB.im` step. Skipped silently if the
        // source DB doesn't ship an `im` table (e.g. user-supplied raw SQLite files).
        let srcHasImTable = (try? srcQueue.read { db in
            (try? Int.fetchOne(db,
                sql: "SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name='im'")) ?? 0
        }) ?? 0 > 0
        var imRows: [Row] = []
        if srcHasImTable {
            imRows = (try? srcQueue.read { db in
                try Row.fetchAll(db, sql: """
                    SELECT code, title, desc, keyboard, disable, selkey, endkey, spacestyle
                    FROM im
                    WHERE code = ?
                """, arguments: [tableName])
            }) ?? []
        }

        // Write into the main DB in a single transaction
        try dbQueue.write { db in
            try db.execute(sql: "DELETE FROM \(tableName)")
            let placeholders = insCols.map { _ in "?" }.joined(separator: ", ")
            let insertSQL = "INSERT INTO \(tableName) (\(insCols.joined(separator: ", "))) VALUES (\(placeholders))"
            for row in srcRows {
                var args: [DatabaseValueConvertible?] = [
                    row["code"] as String?,
                    row["word"] as String?,
                    row["score"] as Int? ?? 0
                ]
                if hasBasescore { args.append(row["basescore"] as Int? ?? 0) }
                if hasCode3r   { args.append(row["code3r"] as String?) }
                try db.execute(sql: insertSQL, arguments: StatementArguments(args))
            }
            // Merge im kv rows: DELETE-then-INSERT, omit `_id` so SQLite assigns fresh ids
            // (matches the explicit-column form proposed for Android).
            if !imRows.isEmpty {
                try db.execute(sql: "DELETE FROM im WHERE code = ?", arguments: [tableName])
                for row in imRows {
                    try db.execute(sql: """
                        INSERT INTO im (code, title, desc, keyboard, disable, selkey, endkey, spacestyle)
                        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                    """, arguments: [
                        row["code"]       as String?,
                        row["title"]      as String?,
                        row["desc"]       as String?,
                        row["keyboard"]   as String?,
                        Self.parseBoolFlag(row["disable"]) ? 1 : 0,
                        row["selkey"]     as String? ?? "",
                        row["endkey"]     as String? ?? "",
                        row["spacestyle"] as String? ?? "",
                    ])
                }
            }
            try db.execute(sql: """
                INSERT INTO im (code, title, desc)
                SELECT ?, 'name', ?
                WHERE NOT EXISTS (
                    SELECT 1 FROM im WHERE code = ? AND title = 'name'
                )
            """, arguments: [
                tableName,
                defaultImFullName(tableName, fallback: tableName),
                tableName,
            ])
        }
        createCodeIndexes([tableName])
    }

    // MARK: - Export / Import Text

    func exportDB(to destPath: String) throws {
        let destURL = URL(fileURLWithPath: destPath)
        if FileManager.default.fileExists(atPath: destPath) {
            try FileManager.default.removeItem(at: destURL)
        }
        try dbQueue.writeWithoutTransaction { db in
            try db.execute(sql: "VACUUM INTO ?", arguments: [destPath])
        }
    }

    func dbPath() -> String { dbQueue.path }

    @discardableResult
    func exportTxtTable(_ table: String, targetFile: URL, imConfig: [LimeImConfigRow]? = nil) -> Bool {
        guard !checkDBConnection() else { return false }
        let isRelated = table == "related"
        if !isRelated && !isValidTableName(table) { return false }
        if FileManager.default.fileExists(atPath: targetFile.path) {
            try? FileManager.default.removeItem(at: targetFile)
        }
        var lines: [String] = []
        if isRelated {
            let related = getRelated(nil, 0, 0)
            guard !related.isEmpty || isEmpty(table) else { return false }
            let useEscapedFormat = related.contains {
                needsEscaping($0.parentWord, delimiter: "|") || needsEscaping($0.childWord, delimiter: "|")
            }
            if useEscapedFormat { lines.append("@format@|lime-text-v2") }
            lines.append("%chardef begin")
            for r in related {
                guard !r.parentWord.isEmpty, !r.childWord.isEmpty else { continue }
                let pword = useEscapedFormat ? escapeField(r.parentWord, delimiter: "|") : r.parentWord
                let cword = useEscapedFormat ? escapeField(r.childWord, delimiter: "|") : r.childWord
                lines.append("\(pword)|\(cword)|\(r.baseScore)|\(r.score)")
            }
            lines.append("%chardef end")
        } else {
            // The order of rows with equal scores is the order of the candidates.
            let records = fetchRecords(table, where: "ifnull(word, '') <> ''", order: "_id ASC")
            guard !records.isEmpty || isEmpty(table) else { return false }
            var useEscapedFormat = records.contains {
                needsEscaping($0.code, delimiter: "|", codeField: true) || needsEscaping($0.word, delimiter: "|")
            }
            guard !records.isEmpty || isEmpty(table) else { return false }
            let configs = imConfig ?? getImConfigList(table, nil)
            if !configs.isEmpty {
                var version = ""
                var name = ""
                var selkey = ""
                var endkey = ""
                var limeendkey = ""
                var spacestyle = ""
                var imkeys = ""
                var imkeynames = ""
                for c in configs {
                    if c.title == "version" { version = c.desc }
                    if c.title == "name" { name = c.desc }
                    if c.title == "selkey" { selkey = c.desc }
                    if c.title == "endkey" { endkey = c.desc }
                    if c.title == "limeendkey" { limeendkey = c.desc }
                    if c.title == "spacestyle" { spacestyle = c.desc }
                    if c.title == "imkeys" { imkeys = c.desc }
                    if c.title == "imkeynames" { imkeynames = c.desc }
                }
                if needsEscaping(version, delimiter: "|")
                    || needsEscaping(name, delimiter: "|")
                    || needsEscaping(selkey, delimiter: "|")
                    || needsEscaping(endkey, delimiter: "|")
                    || needsEscaping(limeendkey, delimiter: "|")
                    || needsEscaping(spacestyle, delimiter: "|")
                    || needsEscaping(imkeys, delimiter: "|")
                    || needsEscaping(imkeynames, delimiter: "|") {
                    useEscapedFormat = true
                }
                if useEscapedFormat { lines.append("@format@|lime-text-v2") }
                let exportVersion = version.isEmpty ? name : version
                if !exportVersion.isEmpty { lines.append("@version@|\(useEscapedFormat ? escapeField(exportVersion, delimiter: "|") : exportVersion)") }
                if !name.isEmpty { lines.append("@cname@|\(useEscapedFormat ? escapeField(name, delimiter: "|") : name)") }
                if !selkey.isEmpty { lines.append("@selkey@|\(useEscapedFormat ? escapeField(selkey, delimiter: "|") : selkey)") }
                if !endkey.isEmpty { lines.append("@endkey@|\(useEscapedFormat ? escapeField(endkey, delimiter: "|") : endkey)") }
                if !limeendkey.isEmpty { lines.append("@limeendkey@|\(useEscapedFormat ? escapeField(limeendkey, delimiter: "|") : limeendkey)") }
                if !spacestyle.isEmpty { lines.append("@spacestyle@|\(useEscapedFormat ? escapeField(spacestyle, delimiter: "|") : spacestyle)") }
                if !imkeys.isEmpty { lines.append("@imkeys@|\(useEscapedFormat ? escapeField(imkeys, delimiter: "|") : imkeys)") }
                if !imkeynames.isEmpty { lines.append("@imkeynames@|\(useEscapedFormat ? escapeField(imkeynames, delimiter: "|") : imkeynames)") }
            } else if useEscapedFormat {
                lines.append("@format@|lime-text-v2")
            }
            lines.append("%chardef begin")
            for r in records {
                guard !(r.word.isEmpty || r.word == "null") else { continue }
                let code = useEscapedFormat ? escapeField(r.code, delimiter: "|") : r.code
                let word = useEscapedFormat ? escapeField(r.word, delimiter: "|") : r.word
                lines.append("\(code)|\(word)|\(r.score)|\(r.baseScore)")
            }
            lines.append("%chardef end")
        }
        let content = lines.joined(separator: "\n")
        do {
            try content.write(to: targetFile, atomically: true, encoding: .utf8)
            return true
        } catch { return false }
    }

    /// False also if the database cannot be read
    private func isEmpty(_ table: String) -> Bool {
        let word = table == "related" ? "pword" : "word"
        return (try? dbQueue.read { try Bool.fetchOne($0, sql: "SELECT NOT EXISTS(SELECT 1 FROM \(table) WHERE ifnull(\(word), '') <> '')") }) == true
    }

    // MARK: - Import cancellation flag (mirrors Android LimeDB.threadAborted)
    var importCancelled: Bool = false

    func importTxtFile(at path: String, tableName: String,
                       progress: ((Int) -> Void)? = nil) throws {
        guard isValidTableName(tableName) else { throw LimeDBError.invalidTableName(tableName) }
        guard let reader = StreamReader(path: path) else { throw LimeDBError.fileNotFound(path) }
        if let number = try StreamReader.firstLineThatIsNotUTF8(path) { throw DBServerError.notUTF8(line: number) }
        let isRelatedTable = tableName == "related"
        if !isRelatedTable { try ensureMappingTable(tableName) }
        let removed = isRelatedTable ? removedPairs() : []
        defer { allowImported(removed) }
        // Mirror Android importTxtTable(): clear prior rows and IM config before
        // import so re-importing the same file replaces rather than duplicates.
        try dbQueue.write { db in
            try db.execute(sql: "DELETE FROM \(tableName)")
            try FirstStart.runAgain(in: db)
        }
        resetImConfig(tableName)
        importCancelled = false
        defer { characterScores = nil }

        let sourceName = URL(fileURLWithPath: path).lastPathComponent
        let isCinFormat = sourceName.lowercased().hasSuffix(".cin")
        var version = ""
        var name = ""
        var selkey = ""
        var endkey = ""
        var limeendkey = ""
        var spacestyle = ""
        var imkeys = ""
        var imkeynamesHeader = ""
        var imkeynames: [String] = []
        var escapedFormat = false

        // Auto-detect delimiter from the first non-comment data line (mirrors Java identifyDelimiter())
        var detectedDelimiter: Character = "\t"
        var inChardef = false
        var inKeyname = false
        var delimiterDetected = false

        var batch: [(code: String, word: String, score: Int, baseScore: Int)] = []
        var relatedBatch: [(pword: String, cword: String, baseScore: Int, userScore: Int)] = []
        let batchSize = 500
        var totalInserted = 0
        var strippedBOM = false
        var importScores = ImportScores()
        for line in reader {
            guard !importCancelled else { break }
            var raw = line
            if !strippedBOM {
                if raw.hasPrefix("\u{FEFF}") { raw.removeFirst() }
                strippedBOM = true
            }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let lowerTrim = trimmed.lowercased()
            if lowerTrim.hasPrefix("%chardef") {
                if lowerTrim.hasSuffix("begin") { inChardef = true }
                else if lowerTrim.hasSuffix("end") { inChardef = false }
                continue
            }
            if lowerTrim.hasPrefix("%keyname") {
                if lowerTrim.hasSuffix("begin") { inKeyname = true }
                else if lowerTrim.hasSuffix("end") { inKeyname = false }
                continue
            }

            if trimmed.hasPrefix("@") {
                let parts = splitLimeMetadataFields(trimmed, escapedFormat: escapedFormat)
                if parts.count >= 2 {
                    let key = parts[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    let value = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
                    switch key {
                    case "@format@":
                        escapedFormat = value.lowercased() == "lime-text-v2"
                    case "@version@":
                        version = value
                    case "@cname@":
                        name = value
                        if version.isEmpty { version = value }
                    case "@selkey@":
                        selkey = value
                    case "@endkey@":
                        endkey = value
                    case "@limeendkey@":
                        limeendkey = value
                    case "@spacestyle@":
                        spacestyle = value
                    case "@imkeys@":
                        imkeys = value
                    case "@imkeynames@":
                        imkeynamesHeader = value
                    default:
                        break
                    }
                }
                continue
            }

            if let meta = parseMetadataLine(trimmed, delimiter: delimiterDetected ? detectedDelimiter : nil) {
                switch meta.key {
                case "version":
                    version = meta.value
                case "cname":
                    name = meta.value
                    if version.isEmpty { version = meta.value }
                case "name":
                    name = meta.value
                case "selkey":
                    selkey = meta.value
                case "endkey":
                    endkey = meta.value
                case "limeendkey":
                    limeendkey = meta.value
                case "spacestyle":
                    spacestyle = meta.value
                default:
                    break
                }
                continue
            }
            // Skip .cin comment lines starting with '#' (e.g. "# Begin" inside the
            // %chardef begin/end block). Without this, comments would be imported
            // as mappings where code="#" and word="Begin"/"End"/etc.
            if trimmed.hasPrefix("#") || trimmed.isEmpty { continue }
            if isCinFormat && !(inChardef || inKeyname) { continue }
            if !isCinFormat && trimmed.hasPrefix("%") { continue }
            if isCinFormat && trimmed.hasPrefix("%") { continue }

            // Detect delimiter from first data line
            if !delimiterDetected {
                detectedDelimiter = identifyDelimiter(trimmed)
                delimiterDetected = true
            }

            var dataLine = trimmed
            if !isCinFormat && detectedDelimiter == " " {
                for run in ["     ", "    ", "   ", "  "] {
                    dataLine = dataLine.replacingOccurrences(of: run, with: " ")
                }
            }
            let parseLine = isCinFormat
                ? dataLine.replacingOccurrences(of: "[ \t]+", with: "\t", options: .regularExpression)
                : dataLine
            let parts = splitEscapedFields(parseLine,
                                           delimiter: isCinFormat ? "\t" : detectedDelimiter,
                                           escapedFormat: escapedFormat)
            if isRelatedTable {
                if parts.count >= 4 {
                    let pword = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
                    let cword = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
                    if !pword.isEmpty && !cword.isEmpty {
                        relatedBatch.append((pword: pword,
                                             cword: cword,
                                             baseScore: Int(parts[2].trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0,
                                             userScore: Int(parts[3].trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0))
                    }
                } else if parts.count == 3 {
                    let combined = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
                    if combined.count > 1 {
                        let splitIndex = combined.index(after: combined.startIndex)
                        relatedBatch.append((pword: String(combined[..<splitIndex]),
                                             cword: String(combined[splitIndex...]),
                                             baseScore: Int(parts[1].trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0,
                                             userScore: Int(parts[2].trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0))
                    }
                }
                if relatedBatch.count >= batchSize {
                    totalInserted += try flushRelatedBatch(&relatedBatch)
                    progress?(totalInserted)
                }
                continue
            }

            if parts.count >= 2 {
                let code = parts[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let word = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
                if inKeyname {
                    imkeys += code
                    if !word.isEmpty { imkeynames.append(word) }
                } else if !code.isEmpty && !word.isEmpty {
                    let score = parts.count > 2 ? (Int(parts[2].trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0) : 0
                    // basescore is authoritative when the field is PRESENT — an explicit `0`
                    // means "low base priority" and is preserved. Fill from the frequency table
                    // only when the field is ABSENT (a `.cin` `code word` line or a `.lime`
                    // `code|word`), i.e. the record never carried a base score. See CIN_LIME_SPEC §2.5.1.
                    let given = parts.count > 3
                    let baseScore = importScores.next(
                        code: code, word: word, given: given,
                        score: given ? (Int(parts[3].trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0) : getBaseScore(word))
                    batch.append((code: code, word: word, score: score, baseScore: baseScore))
                }
            }
            if batch.count >= batchSize {
                totalInserted += try flushBatch(&batch, tableName: tableName)
                progress?(totalInserted)
            }
        }
        if !relatedBatch.isEmpty && !importCancelled {
            totalInserted += try flushRelatedBatch(&relatedBatch)
            progress?(totalInserted)
        }
        if !batch.isEmpty && !importCancelled {
            totalInserted += try flushBatch(&batch, tableName: tableName)
            progress?(totalInserted)
        }
        createCodeIndexes([tableName])
        if !importCancelled {
            setImConfig(tableName, "source", sourceName)
            setImConfig(tableName, "version", Self.ownVersion(version.isEmpty ? sourceName : version))
            setImConfig(tableName, "name", name.isEmpty ? defaultImFullName(tableName, fallback: sourceName) : name)
            setImConfig(tableName, "amount", String(totalInserted))
            setImConfig(tableName, "import", Date().description)
            if !selkey.isEmpty { setImConfig(tableName, "selkey", selkey) }
            if !endkey.isEmpty { setImConfig(tableName, "endkey", endkey) }
            if !limeendkey.isEmpty { setImConfig(tableName, "limeendkey", limeendkey) }
            if !spacestyle.isEmpty { setImConfig(tableName, "spacestyle", spacestyle) }

            let hasImportedImkeys = !imkeys.isEmpty
            let hasImportedImkeynames = !imkeynamesHeader.isEmpty || !imkeynames.isEmpty

            if !imkeys.isEmpty { setImConfig(tableName, "imkeys", imkeys) }
            if !imkeynamesHeader.isEmpty { setImConfig(tableName, "imkeynames", imkeynamesHeader) }
            else if !imkeynames.isEmpty { setImConfig(tableName, "imkeynames", imkeynames.joined(separator: "|")) }
            applyDefaultMetadataForStandardIM(tableName,
                                              hasSelkey: !selkey.isEmpty,
                                              hasEndkey: !endkey.isEmpty,
                                              hasImportedImkeys: hasImportedImkeys,
                                              hasImportedImkeynames: hasImportedImkeynames)
            applyDefaultKeyboardForImportedIM(tableName)
        }
    }

    private func defaultImFullName(_ tableName: String, fallback: String) -> String {
        if let index = Self.IM_CODES.firstIndex(of: tableName), index < Self.IM_FULL_NAMES.count {
            return Self.IM_FULL_NAMES[index]
        }
        return fallback
    }

    /// Fill default metadata by destination table, not by the imported filename.
    /// Imported metadata/keyname blocks always win. Defaults only fill missing fields.
    private func applyDefaultMetadataForStandardIM(_ tableName: String,
                                                    hasSelkey: Bool,
                                                    hasEndkey: Bool,
                                                    hasImportedImkeys: Bool,
                                                    hasImportedImkeynames: Bool) {
        switch tableName {
        case "array":
            if !hasSelkey { setImConfig(tableName, "selkey", "1234567890") }
            if !hasImportedImkeys {
                setImConfig(tableName, "imkeys", LimeDB.ARRAY_IMKEYS)
            }
            if !hasImportedImkeynames {
                setImConfig(tableName, "imkeynames", LimeDB.ARRAY_IMKEYNAMES)
            }
        case "phonetic":
            if !hasSelkey { setImConfig(tableName, "selkey", "123456789") }
            if !hasEndkey { setImConfig(tableName, "endkey", "3467'[]\\=<>?:\"{}|~!@#$%^&*()_+") }
            if !hasImportedImkeys {
                setImConfig(tableName, "imkeys", LimeDB.BPMF_IMKEYS)
            }
            if !hasImportedImkeynames {
                setImConfig(tableName, "imkeynames", LimeDB.BPMF_IMKEYNAMES)
            }
        case "cj", "cj4", "cj5", "ecj", "scj":
            // Cangjie family (倉頡) shares one canonical key layout (matches lime_cj.xml).
            // Reuse CJ_KEY/CJ_CHAR so the labels stay in one place. Selkey is left to the
            // imported file / existing config.
            if !hasImportedImkeys {
                setImConfig(tableName, "imkeys", LimeDB.CJ_KEY)
            }
            if !hasImportedImkeynames {
                setImConfig(tableName, "imkeynames", LimeDB.CJ_CHAR)
            }
        case "dayi":
            // Dayi (大易). Reuse DAYI_KEY/DAYI_CHAR (the same key→radical map the app
            // already uses to render dayi keynames). Selkey is left to the imported
            // file / existing config.
            if !hasImportedImkeys {
                setImConfig(tableName, "imkeys", LimeDB.DAYI_KEY)
            }
            if !hasImportedImkeynames {
                setImConfig(tableName, "imkeynames", LimeDB.DAYI_CHAR)
            }
        case "ez":
            // EZ (輕鬆輸入法). Reuse EZ_KEY/EZ_CHAR (extracted from ez.limedb).
            // Selkey is left to the imported file / existing config.
            if !hasImportedImkeys {
                setImConfig(tableName, "imkeys", LimeDB.EZ_KEY)
            }
            if !hasImportedImkeynames {
                setImConfig(tableName, "imkeynames", LimeDB.EZ_CHAR)
            }
        default:
            break
        }
    }

    /// Returns the default soft-keyboard code for a text-imported IM table.
    /// Keep this in sync with Android LimeDB.getDefaultKeyboardCodeForImportedIM().
    func defaultKeyboardCodeForImportedIM(_ tableName: String) -> String {
        switch tableName {
        case "phonetic":
            return "phonetic"
        case "dayi":
            return "dayisym"
        case "cj", "cj4", "cj5", "ecj", "scj":
            return "cjnum"
        case "array":
            return "arraynum"
        case "array10":
            return "phonenum"
        case "wb":
            return "wb"
        case "hs":
            return "hs"
        case "ez":
            return "ez"
        case "pinyin", "custom":
            // fix#177: Android groups DB_TABLE_CUSTOM with DB_TABLE_PINYIN here.
            // Without the "custom" case an imported custom table fell through to
            // "lime", whose imkb is "lime" — a layout the iOS keyboard extension
            // does not ship — so layout resolution dead-ended and the previously
            // active IM's keyboard stayed on screen.
            return "limenum"
        case "tricode":
            return "limenumsym2"
        default:
            return "lime"
        }
    }

    private func applyDefaultKeyboardForImportedIM(_ tableName: String) {
        let keyboardCode = defaultKeyboardCodeForImportedIM(tableName)
        let desc = getKeyboardConfig(keyboardCode)?.desc ?? keyboardCode
        setIMConfigKeyboard(tableName, desc, keyboardCode)
    }

    /// Auto-detect field delimiter from a data line (mirrors Java identifyDelimiter()).
    /// Checks `|`, `\t`, `,`, space in that priority order.
    private func identifyDelimiter(_ line: String) -> Character {
        if line.contains("|") { return "|" }
        if line.contains("\t") { return "\t" }
        if line.contains(",") { return "," }
        return " "
    }

    private func parseMetadataLine(_ trimmed: String, delimiter: Character?) -> (key: String, value: String)? {
        if trimmed.hasPrefix("@") {
            let delimiterString = String(delimiter ?? (trimmed.contains("|") ? "|" : "\t"))
            let parts = trimmed.components(separatedBy: delimiterString)
            guard parts.count >= 2 else { return nil }
            let key = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "@"))
                .lowercased()
            let value = parts.dropFirst().joined(separator: delimiterString)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : (key, value)
        }

        let lower = trimmed.lowercased()
        for prefix in ["%version", "%cname", "%selkey", "%endkey", "%limeendkey", "%spacestyle"] where lower.hasPrefix(prefix) {
            let rawValue = String(trimmed.dropFirst(prefix.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let key = String(prefix.dropFirst())
            return rawValue.isEmpty ? nil : (key, rawValue)
        }

        return nil
    }

    /// Mirror Android splitLimeMetadataFields(): try each delimiter in priority
    /// order and return [key, value] where value re-joins any trailing fields, so
    /// legacy v1 metadata whose value contains the delimiter survives.
    private func splitLimeMetadataFields(_ line: String, escapedFormat: Bool) -> [String] {
        for delimiter in ["|", "\t", ",", " "] {
            let parts = splitEscapedFields(line, delimiter: Character(delimiter), escapedFormat: escapedFormat)
            if parts.count >= 2, parts[0].trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("@") {
                if parts.count == 2 { return parts }
                let value = parts[1...].joined(separator: delimiter)
                return [parts[0], value]
            }
        }
        return [line]
    }

    private func splitEscapedFields(_ line: String, delimiter: Character, escapedFormat: Bool) -> [String] {
        var fields: [String] = []
        var current = ""
        var escaping = false
        for char in line {
            if escapedFormat && escaping {
                current.append(decodeEscapedCharacter(char))
                escaping = false
            } else if escapedFormat && char == "\\" {
                escaping = true
            } else if char == delimiter {
                fields.append(current)
                current.removeAll(keepingCapacity: true)
            } else {
                current.append(char)
            }
        }
        if escapedFormat && escaping { current.append("\\") }
        fields.append(current)
        return fields
    }

    private func decodeEscapedCharacter(_ char: Character) -> Character {
        switch char {
        case "t": return "\t"
        case "n": return "\n"
        default: return char
        }
    }

    private func escapeField(_ value: String, delimiter: Character) -> String {
        var output = ""
        for char in value {
            switch char {
            case "\\":
                output += "\\\\"
            case let c where c == delimiter:
                output.append("\\")
                output.append(char)
            case "@":
                output += "\\@"
            case "%":
                output += "\\%"
            case "\t":
                output += "\\t"
            case "\n":
                output += "\\n"
            default:
                output.append(char)
            }
        }
        return output
    }

    private func needsEscaping(_ value: String, delimiter: Character, codeField: Bool = false) -> Bool {
        let lower = value.lowercased()
        return value.contains(delimiter)
            || value.contains("\\")
            || value.contains("\t")
            || value.contains("\n")
            || (codeField && value.hasPrefix("@"))
            || (codeField && (lower.hasPrefix("%version")
                || lower.hasPrefix("%cname")
                || lower.hasPrefix("%selkey")
                || lower.hasPrefix("%endkey")
                || lower.hasPrefix("%limeendkey")
                || lower.hasPrefix("%spacestyle")))
    }

    /// Async variant with background dispatch and main-queue completion (mirrors Java Thread spawn).
    func importTxtFileAsync(at path: String, tableName: String,
                            progress: ((Int) -> Void)? = nil,
                            completion: @escaping (Error?) -> Void) {
        importCancelled = false
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            do {
                try self.importTxtFile(at: path, tableName: tableName, progress: { count in
                    DispatchQueue.main.async { progress?(count) }
                })
                DispatchQueue.main.async { completion(nil) }
            } catch {
                DispatchQueue.main.async { completion(error) }
            }
        }
    }

    private func flushBatch(_ batch: inout [(code: String, word: String, score: Int, baseScore: Int)], tableName: String) throws -> Int {
        let count = batch.count
        try dbQueue.write { db in
            for pair in batch {
                if tableName == "phonetic" {
                    let noTone = pair.code.replacingOccurrences(of: "[3467 ]", with: "", options: .regularExpression)
                    try db.execute(
                        sql: "INSERT OR IGNORE INTO \(tableName) (code, word, score, basescore, code3r) VALUES (?, ?, ?, ?, ?)",
                        arguments: [pair.code, pair.word, pair.score, pair.baseScore, noTone])
                } else {
                    try db.execute(
                        sql: "INSERT OR IGNORE INTO \(tableName) (code, word, score, basescore) VALUES (?, ?, ?, ?)",
                        arguments: [pair.code, pair.word, pair.score, pair.baseScore])
                }
            }
            try FirstStart.runAgain(in: db)
        }
        batch.removeAll()
        return count
    }

    private func flushRelatedBatch(_ batch: inout [(pword: String, cword: String, baseScore: Int, userScore: Int)]) throws -> Int {
        let count = batch.count
        try dbQueue.write { db in
            for row in batch {
                try db.execute(
                    sql: "INSERT OR IGNORE INTO related (pword, cword, basescore, score) VALUES (?, ?, ?, ?)",
                    arguments: [row.pword, row.cword, row.baseScore, row.userScore])
            }
            try FirstStart.runAgain(in: db)
        }
        batch.removeAll()
        return count
    }

    func importFromZip(at zipURL: URL, tableName: String) throws {
        guard isValidTableName(tableName) else { throw LimeDBError.invalidTableName(tableName) }
        let archive = try Archive(url: zipURL, accessMode: .read)
        guard let entry = archive.first(where: { $0.path.hasSuffix(".db") }) else { throw LimeDBError.fileNotFound("*.db inside zip") }
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".db")
        defer { try? FileManager.default.removeItem(at: tempURL) }
        try archive.extractChecked(entry, to: tempURL)
        try importFromAttachedDB(sourcePath: tempURL.path, tableName: tableName)
    }

    // MARK: - Register IM

    func registerIM(imName: String, tableName: String, label: String, keyboardId: String) throws {
        try dbQueue.write { db in
            // If the cloud DB merge in `importFromAttachedDB` already produced kv rows
            // for this IM, those rows are authoritative — preserve them and do nothing.
            // Only synthesize a fallback row when the source DB carried no `im` table
            // (e.g. user-supplied raw SQLite, or seed `.limedb` flows).
            let existing = (try? Int.fetchOne(db,
                sql: "SELECT COUNT(*) FROM im WHERE code = ?",
                arguments: [imName])) ?? 0
            if existing > 0 { return }
            try db.execute(sql: """
                INSERT INTO im (code, title, desc, keyboard, disable, selkey, endkey, spacestyle)
                VALUES (?, ?, '', ?, 0, '', '', '')
            """, arguments: [imName, label, keyboardId])
        }
    }

    /// Registers the "custom" (自建) IM in the im table if it is not already present.
    /// Always seeded on explicit user action — even when the custom table is empty.
    /// fix#177: seeds "limenum" to match defaultKeyboardCodeForImportedIM/Android.
    /// The previous 'lime_abc' is the Chinese-mode alphabet layout, whose mode key is
    /// `中` (code -10 → switchToIM) rather than an `abc` English switch, so a custom
    /// user had no way to reach the English keyboard.
    func seedCustomIM() throws {
        try dbQueue.write { db in
            let exists = (try? Int.fetchOne(db,
                sql: "SELECT COUNT(*) FROM im WHERE code = ?",
                arguments: ["custom"]) ?? 0) ?? 0 > 0
            guard !exists else {
                // fix#177: an existing registration may still carry one of the historical
                // unusable values — NULL/'' (unset), 'lime' (old import fallthrough, names
                // a layout iOS does not ship) or 'lime_abc' (old seed, `中` mode key).
                // Repair only those; any other value is a keyboard the user chose.
                try db.execute(sql: """
                    UPDATE im SET keyboard = 'limenum'
                    WHERE code = 'custom'
                      AND title IN ('自建', 'keyboard')
                      AND (keyboard IS NULL OR keyboard IN ('', 'lime', 'lime_abc'))
                """)
                return
            }
            try db.execute(sql: """
                INSERT INTO im (code, title, desc, keyboard, disable, selkey, endkey, spacestyle)
                VALUES ('custom', '自建', '', 'limenum', 0, '', '', '')
            """)
        }
    }

    // MARK: - Factory Reset (mirrors Android restoredToDefault)

    /// Resets all user-learned data to factory state.
    /// On iOS we cannot replace the DB file from a bundled raw resource, so instead we:
    ///   1. Reset scores to 0 in all IM mapping tables.
    ///   2. Delete all user-added records (score > 0 that were not imported from a file, i.e. custom table).
    ///   3. Clear the related phrase learning table.
    ///   4. Clear all in-memory caches.
    func restoredToDefault() {
        guard !checkDBConnection() else { return }
        holdDBConnection()
        defer { unHoldDBConnection() }
        let mappingTables = [
            "phonetic", "dayi", "array", "array10", "cj", "cj4", "cj5", "custom",
            "ecj", "ez", "hs", "pinyin", "scj", "wb",
            "imtable2", "imtable3", "imtable4", "imtable5",
            "imtable6", "imtable7", "imtable8", "imtable9", "imtable10"
        ]
        try? dbQueue.write { db in
            for t in mappingTables {
                // Only reset tables that exist
                let exists = (try? Int.fetchOne(db,
                    sql: "SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name=?",
                    arguments: [t])) ?? 0
                guard exists > 0 else { continue }
                try? db.execute(sql: "UPDATE \(t) SET score = 0")
            }
            // Clear all related-phrase learning
            try? db.execute(sql: "DELETE FROM related")
        }
        if learnsWithLimeCore, (try? dbQueue.read({ try $0.tableExists("ngram") })) == true {
            let result = LimeLd.withText(dbPath()) { lime_learning_reset($0) }
            if result.code != LIME_OK { NSLog("LimeDB: the learning stays: %d, SQLite %d", result.code, result.sqlite) }
        }
        resetCache()
    }

    // MARK: - IM Capability Detection

    /// Literal characters the IM accepts as composing input.
    /// The phonetic family resolves via the active `phoneticKeyboardType`
    /// (BPMF / ETEN26 / HSU / ETEN). Other IMs prefer the table's stored
    /// `imkeys`/`imkeynames`; hardcoded keymaps are fallback only.
    /// Used by the iOS keyboard controller to route iPad dual-sliding punctuation /
    /// full-shape codes (which are guaranteed not to be in any IM's key set) to
    /// the direct-output path instead of corrupting the composing buffer.
    func imKeysForTable(_ tableName: String) -> String {
        let kbType = phoneticKeyboardType
        switch tableName {
        case "phonetic", "et41", "et_41", "eten":
            if kbType.hasPrefix("eten26") || kbType == "et26" { return LimeDB.ETEN26_KEY }
            if kbType.hasPrefix("hsu")                        { return LimeDB.HSU_KEY }
            if kbType == "et_41" || kbType == "eten"          { return LimeDB.ETEN_KEY }
            return LimeDB.BPMF_KEY
        default:
            let stored = getImConfig(tableName, "imkeys") ?? ""
            if !stored.isEmpty { return stored }

            switch tableName {
            case "cj", "cj4", "scj", "cj5", "ecj":
                return LimeDB.CJ_KEY
            case "dayi":
                return LimeDB.DAYI_KEY
            case "array":
                return LimeDB.ARRAY_KEY
            case "array10":
                return LimeDB.ARRAY10_KEY
            default:
                return ""
            }
        }
    }

    /// Companion to `imKeysForTable(_:)` (LIME DB 105): returns the stored `imkeynames`
    /// for a table if non-empty, else the known in-memory default. Lets the keyboard
    /// extension resolve a correct display name for a known standard table whose `im`
    /// row is empty (e.g. a table just restored into a live DB, before the host-app-only
    /// `ensureStandardIMKeyMetadata` backfill has run) without any DB write. `array10`,
    /// `custom`, and unknown tables have no built-in keyname map and resolve to "".
    func imKeyNamesForTable(_ tableName: String) -> String {
        let stored = getImConfig(tableName, "imkeynames") ?? ""
        if !stored.isEmpty { return stored }
        switch tableName {
        case "dayi":
            return LimeDB.DAYI_CHAR
        case "cj", "cj4", "scj", "cj5", "ecj":
            return LimeDB.CJ_CHAR
        case "array":
            return LimeDB.ARRAY_CHAR
        case "ez":
            return LimeDB.EZ_CHAR
        case "phonetic":
            return LimeDB.BPMF_CHAR
        default:
            return ""
        }
    }

    func detectIMCapabilities(tableName: String) -> (hasNumber: Bool, hasSymbol: Bool) {
        guard isValidTableName(tableName) else { return (false, false) }
        let codes = (try? dbQueue.read { db in
            try String.fetchAll(db, sql: "SELECT code FROM \(tableName) LIMIT 200")
        }) ?? []
        var hasNumber = false
        var hasSymbol = false
        for code in codes {
            for ch in code.unicodeScalars {
                let v = ch.value
                if v >= 48 && v <= 57 { hasNumber = true }
                else if (v > 32 && v < 48) || (v > 57 && v < 65) ||
                        (v > 90 && v < 97) || (v > 122 && v < 127) { hasSymbol = true }
            }
            if hasNumber && hasSymbol { break }
        }
        return (hasNumber, hasSymbol)
    }
}

// MARK: - Errors

enum LimeDBError: Error {
    case invalidTableName(String)
    case fileNotFound(String)
}

// MARK: - DatabaseValue helper

private extension DatabaseValue {
    init(value: Any?) {
        if let v = value {
            if let s = v as? String { self = s.databaseValue }
            else if let i = v as? Int { self = i.databaseValue }
            else if let i = v as? Int64 { self = i.databaseValue }
            else if let d = v as? Double { self = d.databaseValue }
            else if let b = v as? Bool { self = b.databaseValue }
            else { self = DatabaseValue.null }
        } else {
            self = DatabaseValue.null
        }
    }
}

// MARK: - StreamReader

private final class StreamReader: Sequence {
    private let fileHandle: FileHandle
    private var buffer = Data()
    private let encoding: String.Encoding
    private let chunkSize = 4096
    private var eof = false

    init?(path: String, encoding: String.Encoding = .utf8) {
        guard let fh = FileHandle(forReadingAtPath: path) else { return nil }
        fileHandle = fh
        self.encoding = encoding
    }
    deinit { fileHandle.closeFile() }

    /// The number of the first line that is not UTF-8 or contains a NUL, nil if the file is good. The iterator below
    /// ends there like at the end of the file, and half a table would replace the good one. The lines of UTF-16 can be
    /// valid UTF-8 by chance, but they contain NUL.
    static func firstLineThatIsNotUTF8(_ path: String) throws -> Int? {
        let data = try Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe)
        let lines = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
        return lines.firstIndex { $0.contains(0) || String(data: $0, encoding: .utf8) == nil }.map { $0 + 1 }
    }

    func makeIterator() -> AnyIterator<String> {
        AnyIterator {
            while true {
                // `Data` indices are not always 0-based after mutation, so translate
                // the absolute `nl` index to an offset from startIndex before using
                // it as a count with `removeFirst`.
                if let nl = self.buffer.firstIndex(of: UInt8(ascii: "\n")) {
                    let lineData = self.buffer[self.buffer.startIndex..<nl]
                    let removeCount = self.buffer.distance(from: self.buffer.startIndex, to: nl) + 1
                    self.buffer.removeFirst(removeCount)
                    return String(data: lineData, encoding: self.encoding)
                }
                if self.eof {
                    // Return any trailing data without a final newline as a last line.
                    if !self.buffer.isEmpty {
                        let tail = self.buffer
                        self.buffer.removeAll(keepingCapacity: false)
                        return String(data: tail, encoding: self.encoding)
                    }
                    return nil
                }
                let chunk = self.fileHandle.readData(ofLength: self.chunkSize)
                if chunk.isEmpty { self.eof = true } else { self.buffer.append(chunk) }
            }
        }
    }
}

// MARK: - Safe Row accessors
//
// GRDB's generic `Row.subscript<Value>(_:) -> Value` calls `try! decode(...)` and
// crashes on NULL columns. The `row["col"] as Type? ?? default` inline form is
// unreliable — Swift overload resolution can still dispatch to the non-optional
// overload, force-decoding and crashing. These helpers bind to a TYPED OPTIONAL
// local first, which unambiguously picks GRDB's `-> Value?` overload.
fileprivate extension Row {
    func optString(_ column: String) -> String? {
        let v: String? = self[column]
        return v
    }
    func optInt(_ column: String) -> Int? {
        let v: Int? = self[column]
        return v
    }
    func optInt64(_ column: String) -> Int64? {
        let v: Int64? = self[column]
        return v
    }
}

/// The base scores of a text import, for one file. A row without a base score gets the score of its word, but never more
/// than a row before it with the same code: LIME sorts by the score, and the order of the file must stay (#91).
/// CIN_LIME_SPEC 2.5.1; ImportScores.java must do the same.
struct ImportScores {
    /// Smart input uses no word below this score.
    private static let lowestFirstScore = 2

    private var lowest: [String: Int] = [:]
    private var codesWithPhrase: Set<String> = []

    /// To be called for each row, in the order of the file. A score that the file has (`given`) is never changed, also 0.
    /// - Parameter score: the score in the file, or else the score of the word
    mutating func next(code: String, word: String, given: Bool, score: Int) -> Int {
        let limit = lowest[code]
        // Counted like length() in SQLite, which decides what a single character is when LIME sorts.
        let single = word.unicodeScalars.count == 1
        var score = score
        if !given {
            if let limit {
                // LIME shows single characters with a score before every phrase of the code.
                score = single && codesWithPhrase.contains(code) ? 0 : min(score, limit)
            } else {
                score = max(score, Self.lowestFirstScore)
            }
        }
        if limit == nil || score < limit! { lowest[code] = score }
        if !single { codesWithPhrase.insert(code) }
        return score
    }
}
