import AppKit
import LimeIME
import LimeMacCore
import SwiftUI

/// The texts of the page. Those of the iPad (DBManagerView.swift) are unchanged.
enum DatabaseText {
    static let title = "資料庫管理"
    static let backup = "備份資料庫"
    static let restore = "還原資料庫"
    static let restoreDefault = "還原預設資料庫"
    static let backupNote = "備份包含所有字根、關聯字及喜好設定。"
    static let restoreNote = "還原後鍵盤將重新載入資料庫。"
    static let confirmTitle = "確認還原"
    static let confirm = "還原後目前所有資料將被取代，確定繼續？"
    static let confirmButton = "還原"
    static let cancel = "取消"
    // New on the Mac.
    static let readable = "備份檔沒有加密，任何取得檔案的人都能讀取內容。"
    static let safety = "還原前會先做安全備份，保留最近 \(SafetyBackup.kept) 份。"
    static let showSafety = "顯示安全備份"
    static let confirmMerge = "這是 DIME 的備份，資料將併入目前的資料，確定繼續？"
    static let defaultWarning = "警告：將清除目前所有輸入法資料表，還原為萊姆內建的預設資料庫。還原前會先做安全備份。"
}

struct DatabasePage: View {
    private struct Chosen {
        let file: URL
        let kind: MacDatabasePackage.Kind
    }

    @State private var status = ""
    @State private var working = false
    @State private var chosen: Chosen?
    @State private var confirmRestore = false
    @State private var confirmDefault = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(DatabaseText.title).font(.largeTitle).bold().padding(.bottom, 20)
                action(notes: [DatabaseText.backupNote, DatabaseText.readable]) {
                    Button(action: backup) {
                        Label(DatabaseText.backup, systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }
                action(notes: [DatabaseText.restoreNote, DatabaseText.safety]) {
                    Button(action: choose) { Label(DatabaseText.restore, systemImage: "arrow.down.circle") }
                        .controlSize(.large)
                    Button(DatabaseText.showSafety, action: showSafety).buttonStyle(.link)
                }
                action(notes: [DatabaseText.defaultWarning], warning: true) {
                    Button(role: .destructive) { confirmDefault = true } label: {
                        Label(DatabaseText.restoreDefault, systemImage: "arrow.counterclockwise.circle")
                    }
                    .controlSize(.large)
                }
                if working { ProgressView("處理中…").padding(.top, 4) }
                if !status.isEmpty {
                    Label(status, systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                        .padding(.top, 4)
                }
            }
            .padding(24)
            .disabled(working)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            guard let notice = UserDefaults.standard.string(forKey: PendingSettings.noticeKey) else { return }
            status = notice
            UserDefaults.standard.removeObject(forKey: PendingSettings.noticeKey)
        }
        .alert(DatabaseText.confirmTitle, isPresented: $confirmRestore, presenting: chosen) { file in
            Button(DatabaseText.confirmButton, role: .destructive) { restore(file) }
            Button(DatabaseText.cancel, role: .cancel) {}
        } message: { file in
            Text(file.kind == .merge ? DatabaseText.confirmMerge : DatabaseText.confirm)
        }
        .alert(DatabaseText.confirmTitle, isPresented: $confirmDefault) {
            Button(DatabaseText.confirmButton, role: .destructive, action: restoreDefault)
            Button(DatabaseText.cancel, role: .cancel) {}
        } message: {
            Text(DatabaseText.confirm)
        }
    }

    private func action<Content: View>(notes: [String], warning: Bool = false,
                                       @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            content()
            ForEach(notes, id: \.self) { note in
                HStack(alignment: .top, spacing: 6) {
                    if warning { Image(systemName: "exclamationmark.triangle.fill").font(.caption2) }
                    Text(note).fixedSize(horizontal: false, vertical: true)
                }
                .font(.footnote)
                .foregroundColor(warning ? .red : .secondary)
            }
        }
        .padding(.bottom, 24)
    }

    private func backup() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "lime_backup_\(Int(Date().timeIntervalSince1970)).zip"
        SettingsWindow.activate()
        panel.begin { answer in
            guard answer == .OK, let file = panel.url else { return }
            working = true
            status = "備份中…"
            DatabaseActions.backup(to: file) { error in
                working = false
                status = error.map { "備份失敗：\($0.localizedDescription)" } ?? "資料庫備份完成"
            }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        SettingsWindow.activate()
        panel.begin { answer in
            guard answer == .OK, let file = panel.url else { return }
            do {
                chosen = Chosen(file: file, kind: try MacDatabasePackage.kind(of: file))
                status = ""
                confirmRestore = true
            } catch { status = "還原失敗：\(DatabaseActions.forUser(error).localizedDescription)" }
        }
    }

    private func restore(_ file: Chosen) {
        working = true
        status = "還原中…"
        DatabaseActions.restore(file.file, kind: file.kind) { finished($0, "資料庫還原完成") }
    }

    private func restoreDefault() {
        working = true
        status = "還原中…"
        DatabaseActions.restoreDefault { finished($0, "已還原預設資料庫") }
    }

    private func finished(_ error: Error?, _ success: String) {
        working = false
        // With the settings missing, the data is restored.
        status = error.map { $0 is SettingsNotRestored ? $0.localizedDescription : "還原失敗：\($0.localizedDescription)" } ?? success
    }

    private func showSafety() {
        guard let live = LimeInputController.database else { return }
        let folder = SafetyBackup.folder(of: live)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        NSWorkspace.shared.open(folder)
    }
}
