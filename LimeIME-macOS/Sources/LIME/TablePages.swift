import AppKit
import LimeIME
import LimeMacCore
import SwiftUI
import UniformTypeIdentifiers

/// What the record and phrase pages do. Call on the main thread.
final class EditModel: ObservableObject {
    @Published var rows: [MacEditing.Row] = []
    @Published var phrases: [MacEditing.Phrase] = []
    @Published var total = 0
    @Published var info: [String: String] = [:]
    @Published var status = ""
    @Published private(set) var busy = false
    var database: () -> URL? = { LimeInputController.database }
    var change: (@escaping (URL) throws -> Void, @escaping (Error?) -> Void) -> Void = {
        LimeInputController.changeDatabase(write: $0, completion: $1)
    }

    /// Reads take a clone, so that no read touches the file that the input method types from.
    private func read<T>(_ work: (URL) throws -> T) throws -> T {
        guard let live = database() else { throw LimeInputController.ChangeFailure.noDatabase }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LIME-read-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        let copy = folder.appendingPathComponent("lime.db")
        try Replacement.clone(live, to: copy)
        return try work(copy)
    }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { status = Self.text(error) }
    }

    private static func text(_ error: Error) -> String {
        switch error {
        case LimeInputController.ChangeFailure.busy: return "資料庫使用中，請再試一次。"
        case LimeInputController.ChangeFailure.noDatabase: return "資料庫尚未就緒。"
        default: return error.localizedDescription
        }
    }

    func loadRecords(_ table: String, query: String, byCode: Bool, page: Int) {
        attempt {
            let result = try read { try MacEditing.records(table, query: query, byCode: byCode, page: page, in: $0) }
            rows = result.rows
            total = result.total
        }
    }

    func loadPhrases(query: String, page: Int) {
        attempt {
            let result = try read { try MacEditing.phrases(query: query, page: page, in: $0) }
            phrases = result.rows
            total = result.total
        }
    }

    func loadInfo(_ table: String) {
        attempt { info = try read { copy in
            try ["name": MacEditing.info(table, "name", in: copy), "version": MacEditing.info(table, "version", in: copy)]
        } }
    }

    func write(_ work: @escaping (URL) throws -> Void, then: @escaping () -> Void) {
        guard !busy else { return }
        busy = true
        status = ""
        change(work) { error in
            self.busy = false
            if let error { self.status = Self.text(error) }
            then()
        }
    }

    func export(_ table: String, asText: Bool, to target: URL) {
        status = ""
        attempt {
            try read { copy in
                if asText { try MacEditing.exportText(table, from: copy, to: target) }
                else { try MacEditing.exportPackage(table, from: copy, to: target) }
            }
            status = "匯出完成"
        }
    }

    /// A file of the user takes the place of the table, or brings related phrases.
    func importFile(_ file: URL, table: String, preserveLearning: Bool, then: @escaping () -> Void) {
        if table == "related" {
            write({ try MacEditing.importPhrases(file, into: $0) }, then: then)
            return
        }
        guard !busy else { return }
        busy = true
        status = ""
        // A large file takes seconds to read, and this is the thread that types.
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try MacEditing.stage(file, table: table) }
            DispatchQueue.main.async {
                self.busy = false
                switch result {
                case .failure(let error): self.status = Self.text(error)
                case .success(let staged):
                    self.write({ try MacEditing.install(staged, table: table, preserveLearning: preserveLearning, into: $0) }) {
                        try? FileManager.default.removeItem(at: staged.deletingLastPathComponent())
                        then()
                    }
                }
            }
        }
    }
}

enum FilePanels {
    static func choose(_ chosen: @escaping (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = ["cin", "lime", "txt", "limedb", "db", "zip"].compactMap { UTType(filenameExtension: $0) }
        SettingsWindow.activate()
        panel.begin { if $0 == .OK, let file = panel.url { chosen(file) } }
    }

    static func save(_ name: String, _ chosen: @escaping (URL) -> Void) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        SettingsWindow.activate()
        panel.begin { if $0 == .OK, let file = panel.url { chosen(file) } }
    }
}

private struct PageBar: View {
    @Binding var page: Int
    let total: Int

    private var pages: Int { max(1, (total + MacEditing.pageSize - 1) / MacEditing.pageSize) }

    var body: some View {
        HStack {
            Button("< 上頁") { page -= 1 }.disabled(page == 0)
            Spacer()
            Text("第 \(page + 1) / \(pages) 頁 · \(total) 筆").font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button("下頁 >") { page += 1 }.disabled(page >= pages - 1)
        }
    }
}

/// The two fields of 新增 and 編輯.
private struct PairSheet: View {
    let title: String
    let labels: (String, String)
    @State var first: String
    @State var second: String
    let save: (String, String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            TextField(labels.0, text: $first)
            TextField(labels.1, text: $second)
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("儲存") { save(first, second); dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(first.isEmpty || second.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 320)
    }
}

private struct Editing<Item>: Identifiable {
    let id = UUID()
    let item: Item?
}

/// The detail page of one table on the iPad: its information, its words, import and export.
struct RecordsPage: View {
    let table: String
    let label: String
    var keepLearning = true
    @StateObject var model = EditModel()
    @State private var query = ""
    @State private var byCode = true
    @State private var page = 0
    @State private var editing: Editing<MacEditing.Row>?
    @State private var deleting: MacEditing.Row?
    @State private var name = ""
    @State private var version = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(label).font(.title.bold())
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack {
                Text("名稱")
                TextField("名稱", text: $name).labelsHidden()
                Text("版本")
                TextField("版本", text: $version).labelsHidden().frame(width: 120)
                Button("儲存") { saveInfo() }
                    .disabled(name.isEmpty || (name == model.info["name"] && version == model.info["version"]))
            }
            Picker("搜尋模式", selection: $byCode) {
                Text("字根").tag(true)
                Text("文字").tag(false)
            }
            .pickerStyle(.segmented)
            TextField("搜尋", text: $query).textFieldStyle(.roundedBorder)
            List(model.rows) { row in
                HStack {
                    Text(row.code).font(.system(.body, design: .monospaced)).frame(maxWidth: .infinity, alignment: .leading)
                    Text(row.word).frame(maxWidth: .infinity, alignment: .leading)
                    Button { editing = Editing(item: row) } label: { Image(systemName: "pencil") }.buttonStyle(.borderless)
                    Button { deleting = row } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                }
            }
            PageBar(page: $page, total: model.total)
            HStack {
                Button("新增") { editing = Editing(item: nil) }
                Spacer()
                Button("匯入檔案…") {
                    FilePanels.choose { model.importFile($0, table: table, preserveLearning: keepLearning) { reload() } }
                }
                Menu("匯出格式") {
                    Button(".lime（文字）") { FilePanels.save("\(table).lime") { model.export(table, asText: true, to: $0) } }
                    Button(".limedb（資料庫）") { FilePanels.save("\(table).limedb") { model.export(table, asText: false, to: $0) } }
                }
                .fixedSize()
            }
            if !model.status.isEmpty { Text(model.status).font(.footnote).foregroundStyle(.secondary) }
        }
        .padding(16)
        .frame(width: 560, height: 560)
        .disabled(model.busy)
        .onAppear(perform: reload)
        .onChange(of: query) { _ in restart() }
        .onChange(of: byCode) { _ in restart() }
        .onChange(of: page) { _ in load() }
        .sheet(item: $editing) { editing in
            PairSheet(title: editing.item == nil ? "新增" : "編輯", labels: ("字根", "文字"),
                      first: editing.item?.code ?? "", second: editing.item?.word ?? "") { code, word in
                model.write({ try MacEditing.save(table, editing.item, code: code, word: word, in: $0) }) { load() }
            }
        }
        .alert("確認刪除", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
               presenting: deleting) { row in
            Button("刪除", role: .destructive) { model.write({ try MacEditing.delete(table, row, in: $0) }) { load() } }
            Button("取消", role: .cancel) {}
        } message: { row in
            Text("確定要刪除「\(row.word)」(\(row.code))？")
        }
    }

    private func load() { model.loadRecords(table, query: query, byCode: byCode, page: page) }
    private func restart() {
        if page == 0 { load() } else { page = 0 }
    }
    private func reload() {
        model.loadInfo(table)
        name = model.info["name"] ?? ""
        version = model.info["version"] ?? ""
        load()
    }
    private func saveInfo() {
        let (newName, newVersion) = (name, version)
        model.write({
            try MacEditing.setInfo(table, "name", newName, in: $0)
            try MacEditing.setInfo(table, "version", newVersion, in: $0)
        }) { reload() }
    }
}

/// 關聯字庫 of the iPad.
struct PhrasesPage: View {
    @StateObject var model = EditModel()
    @State private var query = ""
    @State private var page = 0
    @State private var editing: Editing<MacEditing.Phrase>?
    @State private var deleting: MacEditing.Phrase?
    @State private var clearing = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("關聯字管理").font(.title.bold())
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            TextField("搜尋詞彙", text: $query).textFieldStyle(.roundedBorder)
            List(model.phrases) { phrase in
                HStack {
                    Text(phrase.first).frame(maxWidth: .infinity, alignment: .leading)
                    Text(phrase.next).frame(maxWidth: .infinity, alignment: .leading)
                    Button { editing = Editing(item: phrase) } label: { Image(systemName: "pencil") }.buttonStyle(.borderless)
                    Button { deleting = phrase } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                }
            }
            PageBar(page: $page, total: model.total)
            HStack {
                Button("新增") { editing = Editing(item: nil) }
                Button("清除關聯字庫", role: .destructive) { clearing = true }
                Spacer()
                Button("匯入檔案…") {
                    FilePanels.choose { model.importFile($0, table: "related", preserveLearning: true) { load() } }
                }
                Button("匯出 .limedb…") { FilePanels.save("related.limedb") { model.export("related", asText: false, to: $0) } }
            }
            if !model.status.isEmpty { Text(model.status).font(.footnote).foregroundStyle(.secondary) }
        }
        .padding(16)
        .frame(width: 560, height: 560)
        .disabled(model.busy)
        .onAppear(perform: load)
        .onChange(of: query) { _ in if page == 0 { load() } else { page = 0 } }
        .onChange(of: page) { _ in load() }
        .sheet(item: $editing) { editing in
            PairSheet(title: editing.item == nil ? "新增" : "編輯", labels: ("前詞", "後詞"),
                      first: editing.item?.first ?? "", second: editing.item?.next ?? "") { first, next in
                model.write({ try MacEditing.save(editing.item, first: first, next: next, in: $0) }) { load() }
            }
        }
        .alert("確認刪除", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
               presenting: deleting) { phrase in
            Button("刪除", role: .destructive) { model.write({ try MacEditing.delete(phrase, in: $0) }) { load() } }
            Button("取消", role: .cancel) {}
        } message: { phrase in
            Text("確定要刪除「\(phrase.first) → \(phrase.next)」？")
        }
        .alert("清除關聯字庫", isPresented: $clearing) {
            Button("清除", role: .destructive) { model.write({ try MacEditing.clearPhrases(in: $0) }) { load() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("此操作將清除所有關聯字資料，無法還原。確定繼續？")
        }
    }

    private func load() { model.loadPhrases(query: query, page: page) }
}
