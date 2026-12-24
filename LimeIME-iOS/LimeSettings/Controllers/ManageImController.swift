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

// ManageImController.swift
// LimeIME-iOS
//
// Async record CRUD + pagination for the IM Table Editor.
// Mirrors Android ManageImController.

import Foundation

// MARK: - ManageImController

@MainActor
final class ManageImController: BaseController {

    // MARK: - App Group

    private nonisolated static let appGroupID = LIMEPreferenceManager.suiteName
    private nonisolated static let cacheResetKey = "needsKeyboardCacheReset"

    /// Signal the keyboard extension to clear its in-memory search cache on next activation.
    /// Shared with ManageRelatedController — #161 follow-up: related edits must flush the
    /// keyboard's relatedCache too, exactly like mapping-record edits. nonisolated:
    /// UserDefaults is thread-safe and the related mutations run in detached tasks.
    nonisolated static func markKeyboardCacheDirty() {
        UserDefaults(suiteName: appGroupID)?.set(true, forKey: cacheResetKey)
    }

    nonisolated static let pageSize = 100

    /// Incrementing this causes IMListView to reload its IM list.
    /// Call after any external IM registration change.
    @Published var refreshToken: Int = 0

    func invalidate() { refreshToken += 1 }

    // MARK: - Init

    override init(dbServer: DBServer = .shared, prefs: LIMEPreferenceManager = .shared) {
        super.init(dbServer: dbServer, prefs: prefs)
    }

    // MARK: - SearchServer access

    /// SearchServer backed by the same LimeDB connection as DBServer — used for all queries.
    private var searchServer: SearchServer? { dbServer.makeSearchServer() }

    // MARK: - Load records (async, SwiftUI-friendly)

    /// Fetches one page of records AND the total count via SearchServer.
    /// Call on first appear, after query/mode change, and after any mutation.
    func loadRecords(table: String, query: String?, searchByCode: Bool,
                     page: Int) async -> (records: [LimeRecord], total: Int) {
        let offset = page * ManageImController.pageSize
        let ss = searchServer
        let q = query?.isEmpty == false ? query : nil
        return await Task.detached(priority: .userInitiated) {
            let records = ss?.getRecords(table, q, searchByCode: searchByCode,
                                         ManageImController.pageSize, offset) ?? []
            // No query → SearchServer.countRecords (fast, uses ifnull(word,'') <> '')
            // Active query → countRecordsByWordOrCode (filtered count for correct pagination)
            let total = q != nil
                ? (ss?.countRecordsByWordOrCode(table, q, searchByCode: searchByCode) ?? 0)
                : (ss?.countRecords(table) ?? 0)
            return (records, total)
        }.value
    }

    /// Fetches one page of records only — no COUNT query.
    /// Call for page-turn navigation where the total is already known.
    func loadPage(table: String, query: String?, searchByCode: Bool,
                  page: Int) async -> [LimeRecord] {
        let offset = page * ManageImController.pageSize
        let ss = searchServer
        let q = query?.isEmpty == false ? query : nil
        return await Task.detached(priority: .userInitiated) {
            ss?.getRecords(table, q, searchByCode: searchByCode,
                           ManageImController.pageSize, offset) ?? []
        }.value
    }

    // MARK: - Add record

    func addRecord(table: String, code: String, word: String,
                   score: Int) async -> Result<Void, Error> {
        guard !code.isEmpty, !word.isEmpty else {
            return .failure(ControllerError.validation("字根和文字不能為空"))
        }
        let server = self.dbServer
        let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
            do {
                _ = try server.performEditorMutation(.addMapping(table: table,
                                                                  code: code,
                                                                  word: word,
                                                                  score: score))
                return .success(())
            } catch {
                return .failure(error)
            }
        }.value
        if case .success = result {
            ManageImController.markKeyboardCacheDirty()
        }
        return result
    }

    // MARK: - Update record

    func updateRecord(table: String, id: String, old: LimeRecord? = nil, code: String, word: String,
                      score: Int) async -> Result<Void, Error> {
        guard !code.isEmpty, !word.isEmpty else {
            return .failure(ControllerError.validation("字根和文字不能為空"))
        }
        let server = self.dbServer
        let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
            do {
                let result = try server.performEditorMutation(.updateMapping(table: table,
                                                                             id: id,
                                                                             old: old,
                                                                             code: code,
                                                                             word: word,
                                                                             score: score))
                guard result.affectedRows > 0 else {
                    return .failure(ControllerError.operation("更新失敗"))
                }
                return .success(())
            } catch {
                return .failure(error)
            }
        }.value
        if case .success = result {
            ManageImController.markKeyboardCacheDirty()
        }
        return result
    }

    // MARK: - Delete record

    func deleteRecord(table: String, id: String, old: LimeRecord? = nil) async -> Result<Void, Error> {
        let server = self.dbServer
        let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
            do {
                let result = try server.performEditorMutation(.deleteMapping(table: table, id: id, old: old))
                guard result.affectedRows > 0 else {
                    return .failure(ControllerError.operation("刪除失敗"))
                }
                return .success(())
            } catch {
                return .failure(error)
            }
        }.value
        if case .success = result {
            ManageImController.markKeyboardCacheDirty()
        }
        return result
    }

    // MARK: - IM list

    func loadIMList() async -> [ImConfig] {
        let server = self.dbServer
        return await Task.detached(priority: .userInitiated) {
            (try? server.getAllImConfigs()) ?? []
        }.value
    }

    /// Why the list is empty, if the database cannot be opened.
    func openProblem() async -> String? {
        let server = self.dbServer
        return await Task.detached(priority: .userInitiated) { server.openProblem() }.value
    }

    // MARK: - Toggle IM enabled

    func setIMEnabled(imName: String, enabled: Bool) async {
        let server = self.dbServer
        let localPrefs = self.prefs
        await Task.detached(priority: .userInitiated) {
            server.updateIMEnabled(imName: imName, enabled: enabled)
            await MainActor.run { localPrefs.syncIMActivatedState(dbServer: server) }
        }.value
    }

    // MARK: - Update IM sort order

    func setIMSortOrder(id: Int64, sortOrder: Int) async {
        let server = self.dbServer
        await Task.detached(priority: .background) {
            try? server.updateIMSortOrder(id: id, sortOrder: sortOrder)
        }.value
    }

    // MARK: - Keyboard config

    func loadKeyboards(forIM tableNick: String) async -> (keyboards: [KeyboardConfig], selected: String) {
        let server = self.dbServer
        return await Task.detached(priority: .userInitiated) {
            let list = server.getKeyboardConfigList() ?? []
            let enabled = list.filter { !$0.isDisabled }
            let raw = (try? server.getAllImConfigs().first(where: { $0.tableNick == tableNick }))?.keyboardId ?? ""
            // im.keyboard may store an imkb-style id (e.g. "lime_phonetic").
            // Resolve to the matching keyboard.code so the checkmark comparison works.
            let selected: String
            if enabled.contains(where: { $0.code == raw }) {
                selected = raw
            } else if let match = enabled.first(where: { $0.imkb == raw }) {
                selected = match.code
            } else {
                selected = raw
            }
            return (enabled, selected)
        }.value
    }

    func countRecords(table: String) async -> Int {
        let ss = searchServer
        return await Task.detached(priority: .userInitiated) {
            ss?.countRecords(table) ?? 0
        }.value
    }

    /// Counts rows in the `related` table via DBServer (related has pword/cword, not word).
    func countRelated() async -> Int {
        let server = self.dbServer
        return await Task.detached(priority: .userInitiated) {
            server.countRecords("related", nil, nil)
        }.value
    }

    func setKeyboard(forIM tableNick: String, keyboard: KeyboardConfig) async {
        let server = self.dbServer
        await Task.detached(priority: .background) {
            server.setImConfigKeyboard(tableNick, keyboard)
        }.value
        if tableNick == "phonetic" {
            let type = ManageImController.phoneticType(prefs.phoneticKeyboardType, withLayout: keyboard.code)
            if type != prefs.phoneticKeyboardType { prefs.phoneticKeyboardType = type }
        }
        ManageImController.markKeyboardCacheDirty()
    }

    /// The type says how LIME reads the keys of 注音. Only the four layouts with 注音 symbols stand for a type.
    /// Every other layout shows the same type with other keys, so the keys must still be read in the same way.
    nonisolated static func phoneticType(_ present: String, withLayout code: String) -> String {
        switch code {
        case "phonetic": return "standard"
        case "phoneticet41": return "et_41"
        case "et26": return "eten26_symbol"
        case "hsu": return "hsu_symbol"
        default:
            // The symbol types always show their own layout. The English types read the keys in the same way.
            switch present {
            case "eten26_symbol", "et26": return "eten26"
            case "hsu_symbol": return "hsu"
            default: return present
            }
        }
    }

    func updateIMMetadata(tableNick: String, name: String, version: String) async -> Result<Void, Error> {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedVersion = version.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tableNick.isEmpty else {
            return .failure(ControllerError.validation("輸入法代碼不能為空"))
        }
        guard !trimmedName.isEmpty else {
            return .failure(ControllerError.validation("名稱不能為空"))
        }

        let server = self.dbServer
        await Task.detached(priority: .userInitiated) {
            server.setImConfig(tableNick, "name", trimmedName)
            server.setImConfig(tableNick, "version", trimmedVersion)
        }.value

        ManageImController.markKeyboardCacheDirty()
        invalidate()
        return .success(())
    }

    func updateIMMetadataField(tableNick: String, field: String, value: String) async -> Result<Void, Error> {
        let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tableNick.isEmpty else {
            return .failure(ControllerError.validation("輸入法代碼不能為空"))
        }
        guard field == "name" || field == "version" || field == "limeendkey" else {
            return .failure(ControllerError.validation("欄位不正確"))
        }
        guard field != "name" || !trimmedValue.isEmpty else {
            return .failure(ControllerError.validation("名稱不能為空"))
        }

        let server = self.dbServer
        await Task.detached(priority: .userInitiated) {
            server.setImConfig(tableNick, field, trimmedValue)
        }.value

        ManageImController.markKeyboardCacheDirty()
        invalidate()
        return .success(())
    }

    // MARK: - Protocol-based methods (kept for unit tests with mock views)

    func addRecord(table: String, code: String, word: String,
                   score: Int, view: (any ManageImView)?) {
        guard !code.isEmpty, !word.isEmpty else {
            view?.onError("字根和文字不能為空"); return
        }
        let server = self.dbServer
        Task.detached(priority: .userInitiated) {
            let result: Result<Void, Error>
            do {
                _ = try server.performEditorMutation(.addMapping(table: table,
                                                                 code: code,
                                                                 word: word,
                                                                 score: score))
                ManageImController.markKeyboardCacheDirty()
                result = .success(())
            } catch {
                result = .failure(error)
            }
            await MainActor.run {
                switch result {
                case .success:
                    view?.refreshRecordList()
                case .failure(let error):
                    view?.onError(error.localizedDescription)
                }
            }
        }
    }

    func updateRecord(table: String, id: String, old: LimeRecord? = nil, code: String, word: String,
                      score: Int, view: (any ManageImView)?) {
        guard !code.isEmpty, !word.isEmpty else {
            view?.onError("字根和文字不能為空"); return
        }
        let server = self.dbServer
        Task.detached(priority: .userInitiated) {
            let result: Result<Void, Error>
            do {
                let mutation = try server.performEditorMutation(.updateMapping(table: table,
                                                                               id: id,
                                                                               old: old,
                                                                               code: code,
                                                                               word: word,
                                                                               score: score))
                if mutation.affectedRows > 0 {
                    ManageImController.markKeyboardCacheDirty()
                    result = .success(())
                } else {
                    result = .failure(ControllerError.operation("更新失敗"))
                }
            } catch {
                result = .failure(error)
            }
            await MainActor.run {
                switch result {
                case .success:
                    view?.refreshRecordList()
                case .failure(let error):
                    view?.onError(error.localizedDescription)
                }
            }
        }
    }

    func deleteRecord(table: String, id: String, old: LimeRecord? = nil, view: (any ManageImView)?) {
        let server = self.dbServer
        Task.detached(priority: .userInitiated) {
            let result: Result<Void, Error>
            do {
                let mutation = try server.performEditorMutation(.deleteMapping(table: table, id: id, old: old))
                if mutation.affectedRows > 0 {
                    ManageImController.markKeyboardCacheDirty()
                    result = .success(())
                } else {
                    result = .failure(ControllerError.operation("刪除失敗"))
                }
            } catch {
                result = .failure(error)
            }
            await MainActor.run {
                switch result {
                case .success:
                    view?.refreshRecordList()
                case .failure(let error):
                    view?.onError(error.localizedDescription)
                }
            }
        }
    }

    func loadRecords(table: String, query: String?, searchByCode: Bool,
                     page: Int, view: (any ManageImView)?) {
        let offset = page * ManageImController.pageSize
        let ss = searchServer
        let q = query?.isEmpty == false ? query : nil
        Task.detached(priority: .userInitiated) {
            let records = ss?.getRecords(table, q, searchByCode: searchByCode,
                                         ManageImController.pageSize, offset) ?? []
            let total = q != nil
                ? (ss?.countRecordsByWordOrCode(table, q, searchByCode: searchByCode) ?? 0)
                : (ss?.countRecords(table) ?? 0)
            await MainActor.run {
                view?.displayRecords(records)
                view?.updateRecordCount(total)
            }
        }
    }

    func toggleIMEnabled(imName: String, enabled: Bool, view: (any ManageImView)?) {
        let server = self.dbServer
        let localPrefs = self.prefs
        Task.detached(priority: .userInitiated) {
            server.updateIMEnabled(imName: imName, enabled: enabled)
            await MainActor.run { localPrefs.syncIMActivatedState(dbServer: server) }
            await MainActor.run { view?.refreshRecordList() }
        }
    }

    func updateIMSortOrder(id: Int64, sortOrder: Int) {
        let server = self.dbServer
        Task.detached(priority: .background) {
            try? server.updateIMSortOrder(id: id, sortOrder: sortOrder)
        }
    }

    // MARK: - Remove IM table (mirrors Android SetupImController.clearTable)

    /// Clears all mapping records for the given IM table and resets its im-config rows.
    /// Mirrors Android: searchServer.clearTable(tableName) → LimeDB.clearTable() + resetImConfig()
    /// followed by syncIMActivatedState() to rebuild keyboard_state.
    /// keyboard_list (active IM) is intentionally left unchanged — matches Android behaviour.
    func clearTable(tableNick: String, backupLearning: Bool = false) async -> Result<Void, Error> {
        let server = self.dbServer
        let localPrefs = self.prefs
        let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
            do {
                try server.performTableLifecycleMutation(.delete(table: tableNick,
                                                                 preserveLearning: backupLearning,
                                                                 publishImmediately: true))
                return .success(())
            } catch {
                return .failure(error)
            }
        }.value
        if case .success = result {
            localPrefs.syncIMActivatedState(dbServer: server)
            ManageImController.markKeyboardCacheDirty()
            invalidate()
        }
        return result
    }
}

// MARK: - ControllerError

enum ControllerError: LocalizedError {
    case validation(String)
    case operation(String)

    var errorDescription: String? {
        switch self {
        case .validation(let msg), .operation(let msg): return msg
        }
    }
}
