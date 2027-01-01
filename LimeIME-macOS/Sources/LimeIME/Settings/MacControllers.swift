#if os(macOS)
import Foundation
import GRDB
import SwiftUI

// The controllers of the iPad, for the Mac: the same names and calls. Reads take a private copy of lime.db, and
// writes are for a clone that takes its place (`MacSettings.change`).

/// Work on a private copy of lime.db. It does not block the thread that types.
private func reading<T>(_ work: @escaping (URL) throws -> T) async throws -> T {
    guard let live = MacSettings.database() else { throw CocoaError(.fileNoSuchFile) }
    let clone = MacSettings.clone
    return try await Task.detached(priority: .userInitiated) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LIME-read-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        let copy = folder.appendingPathComponent("lime.db")
        try clone(live, copy)
        return try work(copy)
    }.value
}

private struct ChangeError: LocalizedError {
    let errorDescription: String?
}

@MainActor
private func changing(_ work: @escaping (URL) throws -> Void) async -> Result<Void, Error> {
    await withCheckedContinuation { continuation in
        MacSettings.change(work) { error in
            continuation.resume(returning: error.map { .failure(ChangeError(errorDescription: MacSettings.message($0))) }
                                ?? .success(()))
        }
    }
}

@MainActor
private func opened<T>(_ copy: URL, _ work: (LimeDB) throws -> T) throws -> T {
    let database = try LimeDB(path: copy.path)
    defer { try? database.closeForReplacement() }
    return try work(database)
}

/// What the page of a method reads from the table `im`.
struct MethodInfo {
    var values: [String: String] = [:]
    func getImConfig(_ table: String, _ field: String) -> String { values[field] ?? "" }
}

@MainActor
final class ManageImController: ObservableObject {
    @Published var refreshToken = 0
    /// Why a switch or a removal did not happen.
    @Published var failure: String?
    private var problem: String?

    func invalidate() { refreshToken += 1 }

    func loadIMList() async -> [ImConfig] {
        problem = nil
        let available = MacSettings.available()
        do {
            return try await reading { copy in
                let database = try LimeDB(path: copy.path)
                defer { try? database.closeForReplacement() }
                let configs = try database.getAllImConfigs()
                return try MacTables.tables.compactMap { table -> ImConfig? in
                    guard try available.contains(table) || MacTables.installed(table, in: copy, supplied: nil) != nil else {
                        return nil
                    }
                    return configs.first { $0.tableNick == table }
                }
            }
        } catch {
            problem = MacSettings.message(error)
            return []
        }
    }

    func openProblem() async -> String? { problem }

    func setIMEnabled(imName: String, enabled: Bool) async {
        finish(await changing { try MacTables.setOn(imName, enabled, in: $0) })
        invalidate()
    }

    private func finish(_ result: Result<Void, Error>) {
        if case .failure(let error) = result { failure = error.localizedDescription }
    }

    func info(_ table: String) async -> MethodInfo {
        let values = try? await reading { copy -> [String: String] in
            var values: [String: String] = [:]
            for field in ["name", "version", "source", "limeendkey", "imkeys"] {
                values[field] = try MacEditing.info(table, field, in: copy)
            }
            return values
        }
        return MethodInfo(values: values ?? [:])
    }

    func countRecords(table: String) async -> Int {
        (try? await reading { try MacEditing.records(table, query: "", byCode: true, page: 0, in: $0).total }) ?? 0
    }

    func countRelated() async -> Int {
        (try? await reading { try MacEditing.phrases(query: "", page: 0, in: $0).total }) ?? 0
    }

    func loadRecords(table: String, query: String?, searchByCode: Bool,
                     page: Int) async -> (records: [LimeRecord], total: Int) {
        let result = try? await reading {
            try MacEditing.records(table, query: query ?? "", byCode: searchByCode, page: page, in: $0)
        }
        return (result?.rows.compactMap(\.record) ?? [], result?.total ?? 0)
    }

    func loadPage(table: String, query: String?, searchByCode: Bool, page: Int) async -> [LimeRecord] {
        await loadRecords(table: table, query: query, searchByCode: searchByCode, page: page).records
    }

    private func row(_ id: String, _ old: LimeRecord?) -> MacEditing.Row {
        MacEditing.Row(id: id, code: old?.code ?? "", word: old?.word ?? "", record: old)
    }

    func addRecord(table: String, code: String, word: String) async -> Result<Void, Error> {
        guard !code.isEmpty, !word.isEmpty else { return .failure(ChangeError(errorDescription: "字根和文字不能為空")) }
        return await changing { try MacEditing.save(table, nil, code: code, word: word, in: $0) }
    }

    func updateRecord(table: String, id: String, old: LimeRecord? = nil, code: String,
                      word: String) async -> Result<Void, Error> {
        guard !code.isEmpty, !word.isEmpty else { return .failure(ChangeError(errorDescription: "字根和文字不能為空")) }
        let row = row(id, old)
        return await changing { try MacEditing.save(table, row, code: code, word: word, in: $0) }
    }

    func deleteRecord(table: String, id: String, old: LimeRecord? = nil) async -> Result<Void, Error> {
        let row = row(id, old)
        return await changing { try MacEditing.delete(table, row, in: $0) }
    }

    func updateIMMetadataField(tableNick: String, field: String, value: String) async -> Result<Void, Error> {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard field != "name" || !value.isEmpty else { return .failure(ChangeError(errorDescription: "名稱不能為空")) }
        let result = await changing { file in
            if field == "version" {
                // A page that saves the version as it was changes nothing, also for a table of lime-core.
                guard try value != MacEditing.info(tableNick, field, in: file) else { return }
                try MacEditing.setInfo(tableNick, field, LimeDB.ownVersion(value), in: file)
            } else {
                try MacEditing.setInfo(tableNick, field, value, in: file)
            }
        }
        invalidate()
        return result
    }

    func clearTable(tableNick: String, backupLearning: Bool = false) async -> Result<Void, Error> {
        let result = await changing { try MacTables.remove(tableNick, preserveLearning: backupLearning, from: $0) }
        finish(result)
        invalidate()
        return result
    }
}

@MainActor
final class ManageRelatedController: ObservableObject {
    @Published var refreshToken = 0

    func invalidate() { refreshToken += 1 }

    func loadRelated(query: String?, page: Int) async -> (phrases: [Related], total: Int) {
        let result = try? await reading { try MacEditing.phrases(query: query ?? "", page: page, in: $0) }
        return (result?.rows.map(\.related) ?? [], result?.total ?? 0)
    }

    private func phrase(_ id: Int64, _ old: Related?) -> MacEditing.Phrase? {
        old.map { MacEditing.Phrase(id: id, first: $0.parentWord, next: $0.childWord, related: $0) }
    }

    func addRelated(parentWord: String, childWord: String) async -> Result<Void, Error> {
        await changing { try MacEditing.save(nil, first: parentWord, next: childWord, in: $0) }
    }

    func updateRelated(id: Int64, old: Related? = nil, parentWord: String,
                       childWord: String) async -> Result<Void, Error> {
        guard let present = phrase(id, old) else { return .failure(ChangeError(errorDescription: "更新失敗")) }
        return await changing { try MacEditing.save(present, first: parentWord, next: childWord, in: $0) }
    }

    func deleteRelated(id: Int64, old: Related? = nil) async -> Result<Void, Error> {
        guard let present = phrase(id, old) else { return .failure(ChangeError(errorDescription: "刪除失敗")) }
        return await changing { try MacEditing.delete(present, in: $0) }
    }

    func clearRelated() async -> Result<Void, Error> {
        let result = await changing { try MacEditing.clearPhrases(in: $0) }
        invalidate()
        return result
    }
}

@MainActor
final class SetupImController: ObservableObject {

    func importTxtFile(url: URL, tableName: String, restoreLearning: Bool = false) async -> Result<Int, Error> {
        switch await importFile(url, tableName, restoreLearning) {
        case .success: return .success(await ManageImController().countRecords(table: tableName))
        case .failure(let error): return .failure(error)
        }
    }

    func importDBFile(url: URL, tableName: String, restoreLearning: Bool = false) async -> Result<String, Error> {
        await importFile(url, tableName, restoreLearning).map { tableName }
    }

    /// A large file takes seconds to read, and that is not for the thread that types.
    private func importFile(_ url: URL, _ table: String, _ learning: Bool) async -> Result<Void, Error> {
        let staged: URL
        do { staged = try await Task.detached { try MacEditing.stage(url, table: table) }.value }
        catch { return .failure(error) }
        defer { try? FileManager.default.removeItem(at: staged.deletingLastPathComponent()) }
        return await changing { try MacEditing.install(staged, table: table, preserveLearning: learning, into: $0) }
    }

    func importRelated(url: URL) async -> Result<Void, Error> {
        await changing { try MacEditing.importPhrases(url, into: $0) }
    }

    private func export(_ name: String, _ work: @escaping (URL, URL) throws -> Void) async -> URL? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LIME-share-" + UUID().uuidString)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let target = folder.appendingPathComponent(name)
        do {
            try await reading { try work($0, target) }
            return target
        } catch {
            try? FileManager.default.removeItem(at: folder)
            return nil
        }
    }

    func exportIMAsText(tableNick: String) async -> URL? {
        await export(tableNick + ".lime") { try MacEditing.exportText(tableNick, from: $0, to: $1) }
    }

    func exportIMAsLimedb(tableNick: String) async -> URL? {
        await export(tableNick + ".limedb") { try MacEditing.exportPackage(tableNick, from: $0, to: $1) }
    }

    func exportRelatedAsLimedb() async -> URL? { await exportIMAsLimedb(tableNick: "related") }

    /// Every write is in lime.db already.
    func publishEditorChanges(stem _: String) async -> Result<Void, Error> { .success(()) }
}

/// The downloads of the iPad on the Mac, with the question before a table of the user is replaced (`MethodsModel`).
@MainActor
final class IMDownloadManager: ObservableObject {
    @Published private(set) var installedTables: Set<String> = []
    @Published private(set) var olderTables: Set<String> = []
    @Published private(set) var hasOldPhrases = false
    @Published private(set) var tableChanges = 0

    let model = MethodsModel()
    private var running: IMVariant?
    private var observer: Any?

    init() {
        observer = model.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async {
                self?.show()
                self?.objectWillChange.send()
            }
        }
        refreshInstalledTables()
    }

    func refreshInstalledTables() {
        model.refresh()
        show()
    }

    private func show() {
        let tables = Set(model.installed.keys)
        if tables != installedTables { installedTables = tables; tableChanges += 1 }
        olderTables = Set(model.installed.filter { $0.value.hasUpdate }.keys)
        hasOldPhrases = model.installed["phonetic"]?.hasPhrases == true
        if model.busy == nil, model.question == nil { running = nil }
    }

    var question: MethodsModel.Question? { model.question }
    var message: String? { model.message.values.first }

    func state(for variant: IMVariant) -> IMInstallState {
        if model.busy == variant.tableName, running?.id == variant.id {
            return model.downloading ? .downloading(progress: model.progress) : .importing
        }
        if let message = model.message[variant.tableName] { return .error(message) }
        return installedTables.contains(variant.tableName) ? .installed : .notInstalled
    }

    func install(_ variant: IMVariant, restoreLearning: Bool = false) {
        guard model.busy == nil else { return }
        running = variant
        model.download(MacTables.Source(variant: variant), preserveLearning: restoreLearning)
    }

    /// What the user learned always stays.
    func update(_ table: String) {
        guard let variant = IMCatalog.common(table) else { return }
        install(variant, restoreLearning: true)
    }

    func cancel(_ variant: IMVariant) { model.cancel() }
}
/// 取代 or 保留 the table of the user.
struct ReplaceTableButtons: View {
    let manager: IMDownloadManager

    var body: some View {
        Button("取代目前的字根表", role: .destructive) { manager.model.replaceTable() }
        Button("保留目前的字根表", role: .cancel) { manager.model.keepTable() }
    }

    static func text(_ manager: IMDownloadManager) -> String {
        "下載檔沒有舊表資料清單，無法辨認您新增、修改或刪除的字。"
            + (manager.question?.preserveLearning == true ? "選用過的字會保留，其他改動會被取代。" : "您的改動會被取代。")
            + "選擇「保留目前的字根表」會取消下載並保留現有資料。"
    }
}
#endif
