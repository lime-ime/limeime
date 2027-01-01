import LimeIME
import LimeMacCore
import SwiftUI

/// What the 輸入法 page does. Call on the main thread.
final class MethodsModel: ObservableObject {
    @Published private(set) var installed: [String: MacTables.Installed] = [:]
    /// The table that downloads or is written now. One at a time.
    @Published private(set) var busy: String?
    @Published private(set) var downloading = false
    @Published private(set) var message: [String: String] = [:]
    private var task: URLSessionDownloadTask?

    /// A downloaded table that waits for the answer of the user.
    struct Question {
        let source: MacTables.Source
        let file: URL
        let preserveLearning: Bool
    }
    @Published private(set) var question: Question?

    typealias Write = (URL) throws -> Void
    var database: () -> URL? = { LimeInputController.database }
    var supplied: () -> URL? = { LimeInputController.seed }
    var change: (@escaping Write, @escaping (Error?) -> Void) -> Void = {
        LimeInputController.changeDatabase(write: $0, completion: $1)
    }

    func refresh() {
        guard let live = database() else { return }
        for table in MacTables.tables {
            do { installed[table] = try MacTables.installed(table, in: live, supplied: supplied()) }
            catch { message[table] = error.localizedDescription }
        }
    }

    /// The present table stays until the whole file is here and checked.
    func download(_ source: MacTables.Source, preserveLearning: Bool) {
        guard busy == nil else { return }
        let table = source.table
        busy = table
        downloading = true
        message[table] = nil
        task = MacTables.download(source) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                self.task = nil
                self.downloading = false
                switch result {
                case .failure(let error):
                    self.finish(table, (error as? URLError)?.code == .cancelled ? nil : error)
                case .success(let file):
                    let next = Question(source: source, file: file, preserveLearning: preserveLearning)
                    if MacTables.replacementNeedsQuestion(file, present: self.installed[table]) { self.question = next }
                    else { self.install(next) }
                }
            }
        }
    }

    private func install(_ next: Question) {
        change({ live in try MacTables.install(next.file, next.source, preserveLearning: next.preserveLearning, into: live) }) { error in
            try? FileManager.default.removeItem(at: next.file.deletingLastPathComponent())
            self.finish(next.source.table, error)
        }
    }

    /// The answer: the downloaded table takes the place of the present one.
    func replaceTable() {
        guard let next = question else { return }
        question = nil
        install(next)
    }

    /// The answer: the present table stays, and the download goes.
    func keepTable() {
        guard let next = question else { return }
        question = nil
        try? FileManager.default.removeItem(at: next.file.deletingLastPathComponent())
        finish(next.source.table, nil)
    }

    func cancel() { task?.cancel() }

    func remove(_ table: String, preserveLearning: Bool) {
        apply(table) { try MacTables.remove(table, preserveLearning: preserveLearning, from: $0) }
    }

    func setOn(_ table: String, _ on: Bool) {
        apply(table) { try MacTables.setOn(table, on, in: $0) }
    }

    /// As on the iPad, every method can be turned off, also the last one. The switch waits only for a change that runs.
    func canSwitch(_ table: String) -> Bool { busy == nil }

    private func apply(_ table: String, _ write: @escaping Write) {
        guard busy == nil else { return }
        busy = table
        message[table] = nil
        change(write) { self.finish(table, $0) }
    }

    private func finish(_ table: String, _ error: Error?) {
        busy = nil
        if let failure = error as? LimeInputController.ChangeFailure {
            message[table] = failure == .busy ? "資料庫使用中，請再試一次。" : "資料庫尚未就緒。"
        } else if error as? Replacement.Failure == .notUndone {
            message[table] = "新的資料庫已在使用中，但無法確認已寫入磁碟。"
        } else {
            message[table] = error?.localizedDescription
        }
        refresh()
    }
}

/// The tables of the four methods.
struct MethodsPage: View {
    @StateObject private var model = MethodsModel()
    @State private var phrases = false

    var body: some View {
        Form {
            ForEach(InputMethod.allCases, id: \.self) { method in
                MethodSection(method: method, model: model)
            }
            Section("關聯字庫") {
                Button("瀏覽 / 編輯關聯字庫") { phrases = true }
            }
            Text("目前只列出注音、行列、倉頡和大易。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .onAppear { model.refresh() }
        .sheet(isPresented: $phrases) { PhrasesPage() }
    }
}

private struct MethodSection: View {
    let method: InputMethod
    @ObservedObject var model: MethodsModel
    /// The names of the iPad: one switch for the removal and for the next download.
    @AppStorage private var keepLearning: Bool
    @State private var removing = false
    @State private var browsing = false
    @StateObject private var files = EditModel()

    init(method: InputMethod, model: MethodsModel) {
        self.method = method
        self.model = model
        _keepLearning = AppStorage(wrappedValue: true, "restore_on_import_\(method.rawValue)")
    }

    private var table: String { method.rawValue }

    var body: some View {
        let present = model.installed[table]
        let isOn = !Preferences.offMethods.contains(method)
        Section(method.title) {
            // 行列 has its switch also with 行列40 alone.
            if present != nil || Preferences.availableMethods.contains(method) {
                Toggle("啟用", isOn: Binding(get: { isOn }, set: { model.setOn(table, $0) }))
                    .disabled(!model.canSwitch(table))
            }
            if let present {
                LabeledContent("已安裝 \(present.rows.formatted()) 字") {
                    if !present.version.isEmpty { Text(present.version).font(.caption).foregroundStyle(.secondary) }
                }
            } else {
                Text("未安裝").foregroundStyle(.secondary)
            }
            ForEach(MacTables.sources(table)) { source in
                row(source, present: present)
            }
            if model.busy == table {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(model.downloading ? "下載中…" : "寫入中…")
                    if model.downloading { Button("取消") { model.cancel() } }
                }
            }
            if let message = model.message[table] {
                Text(message).font(.footnote).foregroundStyle(.red)
            }
            if present != nil {
                Button("瀏覽 / 編輯資料表") { browsing = true }
            }
            Button("匯入檔案…") {
                FilePanels.choose { files.importFile($0, table: table, preserveLearning: keepLearning) { model.refresh() } }
            }
            .disabled(model.busy != nil || files.busy)
            if !files.status.isEmpty {
                Text(files.status).font(.footnote).foregroundStyle(.red)
            }
            Toggle(present == nil ? "還原已學習記錄" : "刪除時備份已學習記錄", isOn: $keepLearning)
            if present != nil {
                Button("移除輸入法", role: .destructive) { removing = true }
                    .disabled(model.busy != nil)
            }
        }
        .sheet(isPresented: $browsing, onDismiss: { model.refresh() }) {
            RecordsPage(table: table, label: method.title, keepLearning: keepLearning)
        }
        .alert("移除輸入法", isPresented: $removing) {
            Button("移除", role: .destructive) { model.remove(table, preserveLearning: keepLearning) }
            Button("取消", role: .cancel) {}
        } message: {
            Text(keepLearning
                 ? "此操作將清除「\(method.title)」的所有對應資料。\n已學習記錄將先備份，可在重新匯入時還原。確定繼續？"
                 : "此操作將清除「\(method.title)」的所有對應資料，無法還原。確定繼續？")
        }
        .confirmationDialog("取代目前的\(method.title)表？", isPresented: Binding(
            get: { model.question?.source.table == table }, set: { _ in }
        ), titleVisibility: .visible) {
            Button("取代目前\(method.title)表", role: .destructive) { model.replaceTable() }
            Button("保留目前\(method.title)表", role: .cancel) { model.keepTable() }
        } message: {
            Text("下載檔沒有舊表資料清單，無法辨認您新增、修改或刪除的字。"
                 + (model.question?.preserveLearning == true ? "選用過的字會保留，其他改動會被取代。" : "您的改動會被取代。")
                 + "選擇「保留目前\(method.title)表」會取消下載並保留現有資料。")
        }
    }

    private func row(_ source: MacTables.Source, present: MacTables.Installed?) -> some View {
        let update = present?.hasUpdate == true && source.version != nil
        return LabeledContent {
            Button(update ? "更新" : present == nil ? "安裝" : "下載並取代") {
                model.download(source, preserveLearning: update || keepLearning)
            }
            .disabled(model.busy != nil)
        } label: {
            Text(source.name)
            Text("\(source.records.formatted()) 字 · \(source.size)" + (source.version.map { " · \($0)" } ?? ""))
                .font(.caption)
                .foregroundStyle(.secondary)
            if update {
                Text("有新版字根").font(.caption)
                if present?.hasPhrases == true {
                    Text("新版沒有連打詞，改由智慧選字組詞").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}
