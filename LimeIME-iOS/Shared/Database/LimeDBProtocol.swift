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

// LimeDBProtocol.swift
// Protocol abstracting every LimeDB call made by SearchServer, enabling dependency injection in tests.
// SearchServer's `db` property is typed `any LimeDBProtocol`; production code passes a real `LimeDB`.
// Test code passes a `SpyLimeDB` (or any other conforming double).

import Foundation

// MARK: - LimeDBProtocol

/// All methods and settable properties that SearchServer calls on its `db` field.
protocol LimeDBProtocol: AnyObject {

    // MARK: Preference-driven behaviour knobs
    var learnRelatedWords: Bool { get set }
    var similarCodeCandidatesCap: Int { get set }
    var sortSuggestions: Bool { get set }
    var phoneticKeyboardType: String { get set }

    // MARK: IM / table management
    func getSelkeyForIM(_ imCode: String) -> String
    func setTableName(_ name: String)
    func keyToKeyName(_ code: String?, _ table: String, _ composingText: Bool) -> String

    // MARK: Core mapping queries
    func getMappingByWord(_ keyword: String?, table: String) -> [Mapping]?
    /// The search of lime-core. Nil: there is none, or the database is not ready. Empty: a newer key is there, or the input ended.
    func searchLd(_ typed: String, build: Bool, turn: Int, most: Int) -> [Mapping]?
    /// These typed keys are a code of the present table, or a longer code begins with them.
    func beginsCode(_ typed: String) -> Bool
    /// For each new key. It stops the searches for older keys, and never waits. The result is the `turn` for `searchLd`.
    /// `keys` are all that the user typed and did not pick yet.
    func newLdSearch(_ keys: String) -> Int
    /// `off`: the switches of the user that are off.
    func endLdInput(_ off: LimeLearn.Off)
    /// For a candidate of typed keys, of each table. `commitText` puts it into the application.
    func commitLd(_ picked: Mapping, isFirst: Bool, _ commitText: () -> Void)
    /// Phrases of separate inputs. Not on the main thread.
    func learnLdPhrases(_ phrases: [String], isPicked: Bool, _ off: LimeLearn.Off)
    /// Returns when the inputs that ended are in the database, or when this is not possible now. Not on the main thread.
    func finishLdWriting()
    /// The texts of the ended inputs with several picks, which lime-core has counted. Not on the main thread.
    func countedLdInputs(taking: Bool) -> [String]
    func whenLdWritten(within seconds: TimeInterval, _ done: @escaping () -> Void)

    // MARK: Related phrases
    func isRelatedPhraseExist(_ pword: String?, _ cword: String?) -> Mapping?
    func getRelatedMappings(parentWord: String, limit: Int) throws -> [Mapping]
    /// The words of lime-core after a commit. Nil means: use `getRelatedMappings`.
    func nextWords(after before: String, word: String, limit: Int) -> [Mapping]?

    // MARK: Score / learning
    func learnPick(_ row: Mapping, tableName: String, _ off: LimeLearn.Off) throws
    func raisePickedPair(_ picked: Mapping) throws
    /// Returns true when no other connection writes any more, or false after 20 seconds. Not for the main thread.
    @discardableResult
    func waitForOtherWriter() -> Bool
    func addOrUpdateRelatedPhraseRecord(_ pword: String, _ cword: String?) -> Int
    func addOrUpdateMappingRecord(code: String, word: String, tableName: String) throws
    func addOrUpdateMappingRecord(_ table: String, _ code: String, _ word: String, _ score: Int)

    // MARK: Emoji
    func emojiConvert(_ source: String, _ emoji: Int) -> [Mapping]
    func findEmojiForCandidate(_ candidate: String, locale: LimeDB.EmojiLocale, limit: Int) -> [Mapping]
    func searchEmoji(_ queryText: String, locale: LimeDB.EmojiLocale, limit: Int) -> [Mapping]
    func loadEmojiCategoryPages() -> [[Mapping]]
    func loadRecentEmoji(limit: Int) -> [Mapping]
    func recordEmojiUsage(_ value: String, timestampSeconds: Int64)

    // MARK: Reverse lookup / English
    func getCodeListStringByWord(_ keyword: String, table: String?) -> String?
    func getEnglishSuggestions(_ word: String) -> [String]?

    // MARK: IM config
    func getImConfigList(_ code: String?, _ configEntry: String?) -> [LimeImConfigRow]
    func getImConfig(_ imCode: String?, _ field: String?) -> String?
    func setImConfig(_ imCode: String?, _ field: String?, _ value: String?)
    func setIMConfigKeyboard(_ imCode: String, _ desc: String, _ keyboardCode: String)
    func setImConfigKeyboard(_ imCode: String, _ keyboard: KeyboardConfig)
    func removeImConfig(_ imCode: String?, _ field: String?)
    func resetImConfig(_ imCode: String?)
    func restoredToDefault()

    // MARK: Keyboard config
    func getKeyboardConfigList() -> [KeyboardConfig]?
    func getKeyboardConfig(_ keyboard: String?) -> KeyboardConfig?
    func getKeyboardInfo(_ keyboardCode: String, _ field: String) -> String?
    func detectIMCapabilities(tableName: String) -> (hasNumber: Bool, hasSymbol: Bool)
    func imKeysForTable(_ tableName: String) -> String

    // MARK: Table validation
    func isValidTableName(_ name: String?) -> Bool

    // MARK: Record CRUD
    func getRecordList(_ table: String, _ query: String?, searchByCode: Bool, _ maximum: Int, _ offset: Int) -> [LimeRecord]
    func getRecord(_ table: String, _ id: Int64) -> LimeRecord?
    func addRecord(_ table: String, _ values: [String: Any?]) -> Int64
    @discardableResult func deleteRecord(_ table: String, _ whereClause: String?, _ whereArgs: [String]?) -> Int
    @discardableResult func updateRecord(_ table: String, _ values: [String: Any?], _ whereClause: String?, _ whereArgs: [String]?) -> Int
    func countRecords(_ table: String, _ whereClause: String?, _ whereArgs: [String]?) -> Int

    // MARK: Related table
    func getRelated(_ pword: String?, _ maximum: Int, _ offset: Int) -> [Related]
    /// See `LimeDB.keepsPairsInCore`.
    var keepsPairsInCore: Bool { get }

    // MARK: × and 記住新詞, see LimeDB
    func removeLearned(_ candidate: Mapping) -> Bool
    func remember(_ units: [LimePhrases.Unit]) -> Bool
    func completeUnits(_ units: [LimePhrases.Unit]) -> [LimePhrases.Unit]
    func charactersLike(_ unit: LimePhrases.Unit) -> [LimePhrases.Unit]

    // MARK: 編輯字碼, see LimeDB
    func codes(of word: String) -> [String]
    func isModelPhrase(_ word: String) -> Bool
    func canRemove(_ candidate: Mapping) -> Bool
    func codeKeys() -> [(key: String, name: String, cap: String)]
    func changeCode(of word: String, from old: String?, to new: String?, appDatabase: URL?) -> Bool

    // MARK: Backup / restore
    func backupUserRecords(_ table: String)
    func restoreUserRecords(_ table: String) -> Int
    func checkBackupTable(_ table: String) -> Bool
    func getBackupTableRecords(_ backupTableName: String) -> [[String: Any]]?
    @discardableResult func dropBackupTable(_ table: String) -> Bool

    // MARK: Cache / misc
    func clearTable(_ table: String)
    func resetCache()
    func checkPhoneticKeyboardSetting()
    func hanConvert(_ input: String, _ hanOption: Int) -> String
}

extension LimeDBProtocol {
    func searchLd(_ typed: String, build: Bool, turn: Int, most: Int) -> [Mapping]? { nil }
    func beginsCode(_ typed: String) -> Bool { true }
    func newLdSearch(_ keys: String) -> Int { 0 }
    func nextWords(after before: String, word: String, limit: Int) -> [Mapping]? { nil }
    func endLdInput(_ off: LimeLearn.Off) {}
    func commitLd(_ picked: Mapping, isFirst: Bool, _ commitText: () -> Void) { commitText() }
    func learnLdPhrases(_ phrases: [String], isPicked: Bool, _ off: LimeLearn.Off) {}
    func countedLdInputs(taking: Bool) -> [String] { [] }
    var keepsPairsInCore: Bool { false }
    func removeLearned(_ candidate: Mapping) -> Bool { false }
    func remember(_ units: [LimePhrases.Unit]) -> Bool { false }
    func completeUnits(_ units: [LimePhrases.Unit]) -> [LimePhrases.Unit] { units }
    func charactersLike(_ unit: LimePhrases.Unit) -> [LimePhrases.Unit] { [unit] }
    func codes(of word: String) -> [String] { [] }
    func isModelPhrase(_ word: String) -> Bool { false }
    func canRemove(_ candidate: Mapping) -> Bool { false }
    func codeKeys() -> [(key: String, name: String, cap: String)] { [] }
    func changeCode(of word: String, from old: String?, to new: String?, appDatabase: URL?) -> Bool { false }
    func finishLdWriting() {}
    func whenLdWritten(within seconds: TimeInterval, _ done: @escaping () -> Void) { done() }
}

// MARK: - LimeDB: LimeDBProtocol

/// Retroactive conformance — LimeDB already implements every requirement above.
/// No forwarding stubs are needed; this declaration is enough for the compiler.
extension LimeDB: LimeDBProtocol {}
