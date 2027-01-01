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

// IMInstallView.swift
// LimeIME-iOS
//
// IM install screen — local file import + cloud download.
// Spec §5.3.

import SwiftUI
import UniformTypeIdentifiers

#if os(macOS)
// The grouped form of macOS is what an inset grouped list is on the iPad.
private typealias List<Content: View> = Form<Content>
private typealias Section = LimeSection
#endif

// MARK: - IMInstallView

struct IMInstallView: View {

    let onRefresh: (() -> Void)?

    @EnvironmentObject private var setupController: SetupImController
    @EnvironmentObject private var manageRelatedController: ManageRelatedController

    @State private var showFilePicker = false
    @State private var pickerType: ImportType = .db
    @State private var pendingTableName: String = ""  // §13.3: fixed tableName for the pending import
    @State private var isImporting = false
    @State private var showsLocalImportOverlay = false
    // Invisible probe: focusing it summons LimeIME so the extension runs its cold→hot
    // sync right after an install — the active IM then shows on the first keyboard
    // appearance instead of only after a re-open. Mirrors DBManagerView's sync probe.
    @State private var probeText = ""
    @FocusState private var probeFocused: Bool
    @State private var probeActive = false
    @State private var syncDoneObserver: SyncSignalObserver?
    @State private var statusMessage = ""

    // Cloud download state
    @StateObject private var downloadManager: IMDownloadManager
    @State private var expandedFamilies: Set<String> = []
    @State private var searchText = ""
    @State private var asksBeforeRelatedImport = false
    @State private var hasPendingExternalImport: Bool = false
    @State private var pendingExternalChoice: PendingExternalImportChoice?
    @State private var showExternalImportChoiceDialog = false

    enum ImportType { case db, txt, relatedDb }

    private struct PendingExternalImportChoice: Identifiable {
        let id = UUID()
        let tableName: String
        let requestedType: ImportType
    }

    @MainActor
    init(onRefresh: (() -> Void)? = nil, downloadManager: IMDownloadManager? = nil) {
        self.onRefresh = onRefresh
        _downloadManager = StateObject(wrappedValue: downloadManager ?? IMDownloadManager())
    }

    var filteredFamilies: [IMFamily] {
        let families = IMCatalog.families
        if searchText.isEmpty { return families }
        let q = searchText.lowercased()
        return families.compactMap { family in
            let nameMatch = family.chineseName.localizedCaseInsensitiveContains(q) ||
                            family.englishName.localizedCaseInsensitiveContains(q)
            // Keep families with no variants if the family name matches (e.g. 自建)
            if family.variants.isEmpty {
                return nameMatch ? family : nil
            }
            let variants = family.variants.filter {
                $0.name.localizedCaseInsensitiveContains(q) || nameMatch
            }
            guard !variants.isEmpty else { return nil }
            return IMFamily(id: family.id, chineseName: family.chineseName,
                            englishName: family.englishName, description: family.description,
                            systemIcon: family.systemIcon, variants: variants)
        }
    }

    var body: some View {
        List {
            // MARK: Search — inline TextField row.
            // iOS 18's floating tab bar hoists any `.searchable(...)` field
            // inside a TabView+NavigationStack into the tab pill, where it
            // gets clipped on iPad 11". Rendering the field as a regular
            // List row keeps the search local to this view and avoids the
            // hoisting entirely.
            Section {
                HStack {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("搜尋輸入法", text: $searchText)
#if os(iOS)
                        .textInputAutocapitalization(.never)
#endif
                        .autocorrectionDisabled()
                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .setupMatchedSectionBlock()

            // MARK: Status
            if !statusMessage.isEmpty {
                Section(header: Text("狀態")) {
                    Text(statusMessage)
                        .font(.footnote)
                        .foregroundColor(.secondary)
                    if hasPendingExternalImport {
                        Button("取消外部檔案") {
                            clearPendingExternalImport()
                        }
                    }
                }
                .setupMatchedSectionBlock()
            }

            // MARK: Per-IM DisclosureGroups (§5.3 / §13.3)
            // Each group shows cloud variant rows (built-in IMs only) + local import buttons.
            // The 自建 group shows only local import buttons (no cloud variants).
            Section(header: Text("下載 / 匯入輸入法")) {
                ForEach(filteredFamilies) { family in
                    FamilyInstallGroup(
                        family: family,
                        isInstalled: downloadManager.installedTables.contains(family.id),
                        isExpanded: Binding(
                            get: { !downloadManager.installedTables.contains(family.id) && expandedFamilies.contains(family.id) },
                            set: { expanded in
                                guard !downloadManager.installedTables.contains(family.id) else { return }
                                if expanded { expandedFamilies.insert(family.id) }
                                else { expandedFamilies.remove(family.id) }
                            }
                        ),
                        downloadManager: downloadManager,
                        onImportDB: {
                            beginImport(for: family.id, requestedType: .db)
                        },
                        onImportTxt: {
                            beginImport(for: family.id, requestedType: .txt)
                        }
                    )
                }

                DisclosureGroup(
                    isExpanded: Binding(
                        get: { expandedFamilies.contains("related") },
                        set: { expanded in
                            if expanded { expandedFamilies.insert("related") }
                            else { expandedFamilies.remove("related") }
                        }
                    )
                ) {
                    Button {
                        asksBeforeRelatedImport = true
                    } label: {
                        Label("匯入 .limedb", systemImage: "archivebox")
                            .foregroundColor(.accentColor)
                    }
                    .accessibilityIdentifier("import_related")
                    .alert("匯入關聯字庫", isPresented: $asksBeforeRelatedImport) {
                        Button("繼續") { beginImport(for: "related", requestedType: .relatedDb) }
                        Button("取消", role: .cancel) {}
                    } message: {
                        Text("檔案裡的關聯字會取代萊姆內建的關聯字。您學習過和自己加入的關聯字會保留。")
                    }
                } label: {
                    // LIME always has related words, so unlike an input method this group is never locked.
                    Label("關聯字庫", systemImage: "text.bubble")
                }
            }
            .setupMatchedSectionBlock()
        }
#if os(iOS)
        .listStyle(.insetGrouped)
#endif
        .setupMatchedGroupedSurface()
        // No manual refresh action: installed state is re-queried automatically
        // on appear and after every download/import (see refreshInstallStates /
        // downloadManager.installedTables). LIME_SETTINGS.md §5.3.
        .constrainedDetailLayout("下載 / 匯入輸入法")
        .onAppear {
            refreshInstallStates()
            prepareExternalImportIfNeeded()
            ensureSyncDoneObserver()
        }
#if os(iOS)
        .onReceive(NotificationCenter.default.publisher(for: .limeExternalImport)) { note in
            if let url = note.object as? URL { prepareExternalImport(url) }
        }
#else
        .confirmationDialog("取代目前的字根表？", isPresented: Binding(
            get: { downloadManager.question != nil }, set: { _ in }), titleVisibility: .visible) {
            ReplaceTableButtons(manager: downloadManager)
        } message: {
            Text(ReplaceTableButtons.text(downloadManager))
        }
#endif
        .onChange(of: downloadManager.installedTables) { newTables in
            // Expand groups for tables that just became uninstalled
            for family in IMCatalog.families where !newTables.contains(family.id) {
                expandedFamilies.insert(family.id)
            }
        }
        .fileImporter(
            isPresented: $showFilePicker,
            allowedContentTypes: allowedTypes(),
            allowsMultipleSelection: false
        ) { result in
            handleFileImport(result: result)
        }
        .confirmationDialog(
            "已收到外部檔案",
            isPresented: $showExternalImportChoiceDialog,
            titleVisibility: .visible,
            presenting: pendingExternalChoice
        ) { choice in
            Button("匯入外部檔案") {
                usePendingExternalImport(choice)
            }
            Button("選擇其他檔案") {
                clearPendingExternalImport(message: nil)
                startManualFilePicker(for: choice.tableName, requestedType: choice.requestedType)
            }
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text("要使用剛收到的外部檔案，還是改選其他檔案？")
        }
        .overlay {
            if showsLocalImportOverlay {
                ZStack {
                    SettingsTheme.overlayScrim.ignoresSafeArea()
                    ProgressView("匯入中…")
                        .padding(SettingsMetrics.modalPadding)
                        .background(RoundedRectangle(cornerRadius: SettingsMetrics.modalCornerRadius)
                            .fill(SettingsTheme.overlayCardBackground)
                            .shadow(radius: SettingsMetrics.modalShadowRadius))
                }
            }
        }
        .onChange(of: downloadManager.installedTables) { _ in
            onRefresh?()
        }
        // Not when the page opens: the keyboard would cover the import buttons for up to 3 s and take the taps.
        .onChange(of: downloadManager.tableChanges) { _ in
            triggerSyncProbe()
        }
        .background(
            TextField("", text: $probeText)
                .focused($probeFocused)
                .frame(width: SettingsMetrics.invisibleProbeSize,
                       height: SettingsMetrics.invisibleProbeSize)
                .opacity(SettingsMetrics.invisibleProbeOpacity)
                .autocorrectionDisabled(true)
                .accessibilityHidden(true)
        )
    }

    /// After an install/uninstall, summon LimeIME with the invisible probe so the
    /// extension runs its cold→hot sync now — the active IM then shows on the first
    /// keyboard appearance instead of only after a re-open.
    private func triggerSyncProbe() {
#if os(iOS)
        // Without LIME in the keyboard list of iOS, another keyboard would come and no sync would run.
        guard SetupDetection.isKeyboardInSystemList() else { return }
        probeActive = true
        probeFocused = true
        // Dismiss the instant the keyboard rings `.syncScanDone` (its scan finished) — the 3 s
        // window is only a fallback for a missed signal. See DBManagerView for the rationale.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
            probeActive = false
            probeFocused = false
        }
#endif
    }

    private func ensureSyncDoneObserver() {
#if os(iOS)
        guard syncDoneObserver == nil else { return }
        syncDoneObserver = SyncSignalObserver(signal: .syncScanDone) {
            if probeActive {
                probeActive = false
                probeFocused = false
            }
        }
#endif
    }

    // MARK: - Helpers

    private func allowedTypes() -> [UTType] {
        switch pickerType {
        case .db, .relatedDb: return [UTType.item]
        case .txt:            return [UTType.plainText, .item]
        }
    }

    private func refreshInstallStates() {
        downloadManager.refreshInstalledTables()
        // All families start expanded; isExpanded binding getter collapses installed ones.
        expandedFamilies = Set(IMCatalog.families.map { $0.id })
    }

    private func beginImport(for tableName: String, requestedType: ImportType) {
        if pendingLimeExternalImportURL != nil {
            pendingExternalChoice = PendingExternalImportChoice(tableName: tableName, requestedType: requestedType)
            showExternalImportChoiceDialog = true
            return
        }
        startManualFilePicker(for: tableName, requestedType: requestedType)
    }

    private func startManualFilePicker(for tableName: String, requestedType: ImportType) {
        pickerType = requestedType
        pendingTableName = tableName
#if os(macOS)
        FilePanels.choose(requestedType == .txt ? ["cin", "lime", "txt"] : ["limedb", "db", "zip"]) {
            handleFileImport(result: .success([$0]))
        }
#else
        showFilePicker = true
#endif
    }

    private func usePendingExternalImport(_ choice: PendingExternalImportChoice) {
        pendingExternalChoice = nil
        showExternalImportChoiceDialog = false
        guard let externalURL = pendingLimeExternalImportURL else {
            startManualFilePicker(for: choice.tableName, requestedType: choice.requestedType)
            return
        }
        let ext = externalURL.pathExtension.lowercased()
        if choice.tableName == "related" && ext != "limedb" && ext != "zip" {
            statusMessage = "關聯字庫只支援匯入 .limedb 檔案。"
            hasPendingExternalImport = true
            return
        }
        pickerType = importType(for: externalURL, fallback: choice.requestedType)
        pendingTableName = choice.tableName
        pendingLimeExternalImportURL = nil
        hasPendingExternalImport = false
        handleSelectedImportURL(externalURL)
    }

    private func prepareExternalImportIfNeeded() {
        if let url = pendingLimeExternalImportURL { prepareExternalImport(url) }
    }

    private func prepareExternalImport(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        guard ["limedb", "zip", "lime", "cin"].contains(ext) else { return }
        hasPendingExternalImport = true
        statusMessage = "已收到外部檔案，請選擇要匯入的輸入法。"
        showsLocalImportOverlay = false
    }

    private func clearPendingExternalImport(message: String? = "已取消外部檔案。") {
        if let url = pendingLimeExternalImportURL {
            try? FileManager.default.removeItem(at: url)
        }
        pendingLimeExternalImportURL = nil
        pendingExternalChoice = nil
        showExternalImportChoiceDialog = false
        hasPendingExternalImport = false
        if let message { statusMessage = message }
    }

    private func importType(for url: URL, fallback: ImportType) -> ImportType {
        let ext = url.pathExtension.lowercased()
        if ext == "limedb" || ext == "zip" {
            return fallback == .relatedDb ? .relatedDb : .db
        }
        return .txt
    }

    private func handleFileImport(result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first else { return }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        let importURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(UUID().uuidString)_\(url.lastPathComponent)")
        do {
            try? FileManager.default.removeItem(at: importURL)
            try FileManager.default.copyItem(at: url, to: importURL)
            handleSelectedImportURL(importURL)
        } catch {
            statusMessage = "匯入失敗：\(error.localizedDescription)"
            isImporting = false
            showsLocalImportOverlay = false
            pendingTableName = ""
        }
    }

    private func handleSelectedImportURL(_ importURL: URL) {
        isImporting = true
        showsLocalImportOverlay = pickerType == .relatedDb
        statusMessage = ""

        let ext = importURL.pathExtension.lowercased()
        // Use only the IM selected by the import button that launched the picker.
        // Source filenames are metadata only and must not decide the import target.
        guard !pendingTableName.isEmpty else {
            statusMessage = "請先選擇要匯入的輸入法，再選擇檔案。"
            isImporting = false
            showsLocalImportOverlay = false
            try? FileManager.default.removeItem(at: importURL)
            return
        }
        let tableName = pendingTableName
        let seedCustomAfter = (tableName == "custom")

        Task { @MainActor in
            defer {
                try? FileManager.default.removeItem(at: importURL)
                isImporting = false
                showsLocalImportOverlay = false
                pendingTableName = ""
            }
            if pickerType == .relatedDb {
#if os(macOS)
                switch await setupController.importRelated(url: importURL) {
                case .success: statusMessage = "關聯字庫匯入完成"
                case .failure(let error): statusMessage = "匯入失敗：\(error.localizedDescription)"
                }
#else
                let server = DBServer.shared
                do {
                    try await Task.detached(priority: .userInitiated) {
                        try server.importDbRelated(sourcedb: importURL)
                    }.value
                    statusMessage = "關聯字庫匯入完成"
                } catch {
                    statusMessage = "匯入失敗：\(DBServerError.forUser(error).localizedDescription)"
                }
#endif
                manageRelatedController.invalidate()
            } else if ext == "limedb" || ext == "zip" {
                let restoreLearning = LIMEPreferenceManager.shared.restoreOnImport(for: tableName)
                LIMEPreferenceManager.shared.setRestoreOnImport(restoreLearning, for: tableName)
                let r = await setupController.importDBFile(url: importURL, tableName: tableName,
                                                           restoreLearning: restoreLearning)
                switch r {
                case .success(let table):
                    if seedCustomAfter { registerOwnTable() }
                    statusMessage = "已成功匯入 \(table)"
                    downloadManager.refreshInstalledTables()
                    onRefresh?()
                case .failure(let error):
                    statusMessage = "匯入失敗：\(error.localizedDescription)"
                }
            } else {
                let restoreLearning = LIMEPreferenceManager.shared.restoreOnImport(for: tableName)
                LIMEPreferenceManager.shared.setRestoreOnImport(restoreLearning, for: tableName)
                let r = await setupController.importTxtFile(url: importURL, tableName: tableName,
                                                            restoreLearning: restoreLearning)
                switch r {
                case .success(let count):
                    if seedCustomAfter { registerOwnTable() }
                    statusMessage = "文字檔匯入完成，共 \(count) 筆"
                    downloadManager.refreshInstalledTables()
                    onRefresh?()
                case .failure(let error):
                    statusMessage = "匯入失敗：\(error.localizedDescription)"
                }
            }
        }
    }
}

/// What follows an import into 自建. Nothing on the Mac: `MacTables.install` registers it. `DBServer.shared` there
/// would open the lime.db of the input method a second time and keep it open, and then nothing could take its place (#455).
@MainActor func registerOwnTable() {
#if os(iOS)
    try? DBServer.shared.seedCustomIM()
#endif
}

// MARK: - FamilyInstallGroup

private struct FamilyInstallGroup: View {
    let family: IMFamily
    let isInstalled: Bool
    @Binding var isExpanded: Bool
    @ObservedObject var downloadManager: IMDownloadManager
    let onImportDB: () -> Void
    let onImportTxt: () -> Void

    @State private var hasBackup: Bool = false

    private var restoreOnImport: Bool {
        get { LIMEPreferenceManager.shared.restoreOnImport(for: family.id) }
        nonmutating set { LIMEPreferenceManager.shared.setRestoreOnImport(newValue, for: family.id) }
    }
    private var restoreOnImportBinding: Binding<Bool> {
        Binding(get: { restoreOnImport }, set: { restoreOnImport = $0 })
    }

    /// The offer of the present table for an installed older one
    private var update: IMVariant? { isInstalled && downloadManager.olderTables.contains(family.id) ? IMCatalog.common(family.id) : nil }

    var body: some View {
        // An installed family never opens. In the label of a DisclosureGroup, a tap goes to the group and never to the button of the offer.
        Group { if update != nil { header } else { group } }
        .task(id: isInstalled) {
            // Backup tables are keyed by the variant's `tableName` (set when the IM was
            // imported), which is NOT always equal to `family.id` — e.g. cangjie family
            // has variants with tableNames "cj", "cj5", "scj", "ecj". Check every
            // distinct tableName the family covers, plus family.id as fallback.
            //
            // Also honour the `user_backed_up_<tableNick>` flag set by IMDetailView
            // when the user removed the IM with backup enabled. checkBackupTable
            // returns false when the backup table has 0 rows (no learned records
            // existed at delete time, since backup only includes score>0). The
            // toggle should still appear so the user's intent is preserved.
            let candidates: Set<String> = Set(family.variants.map { $0.tableName }).union([family.id])
            let ud = UserDefaults.standard
            let userOpted = candidates.contains { ud.bool(forKey: "user_backed_up_\($0)") }
#if os(macOS)
            // The switch of the learned words is always there: lime.db is not read here.
            hasBackup = true
            _ = userOpted
#else
            let backup = await Task.detached(priority: .background) {
                let ss = DBServer.shared.makeSearchServer()
                return candidates.contains { ss?.checkBackupTable($0) ?? false }
            }.value
            hasBackup = backup || userOpted
#endif
            if hasBackup && !isInstalled {
                isExpanded = true
            }
        }
    }

    private var header: some View {
        HStack(spacing: SettingsMetrics.imRowSpacing) {
            // Same grey rounded-square representative-character badge as the
            // IM-list page (ㄅ / 倉 / 速 / 易 / 行 / 拼 …).
            InstallBadge(character: installBadgeCharacter(for: family))
            Text(family.chineseName)
            if isInstalled {
                Spacer()
                if let update {
                    TableUpdateView(variant: update, manager: downloadManager)
                } else {
                    Text("已安裝")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
    }

    private var group: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            if hasBackup {
                Toggle("還原已學習記錄", isOn: restoreOnImportBinding)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }
            ForEach(family.variants) { variant in
                VariantRow(variant: variant, manager: downloadManager, installOverride: { v in
                    downloadManager.install(v, restoreLearning: restoreOnImport)
                })
            }
            Button(action: onImportDB) {
                Label("匯入 .limedb", systemImage: "archivebox")
                    .foregroundColor(.accentColor)
            }
            Button(action: onImportTxt) {
                Label("匯入 .cin / .lime", systemImage: "doc.text")
                    .foregroundColor(.accentColor)
            }
        } label: { header }
    }

    /// Representative character for the family badge — same rule as the IM-list
    /// page: first char of the name, except 注音→ㄅ, 大易→易,
    /// 倉頡-family (cj/cj4/cj5/scj)→倉, 行列10→10.
    private func installBadgeCharacter(for family: IMFamily) -> String {
        switch family.id {
        case "phonetic":              return "ㄅ"
        case "cj", "cj4", "cj5", "scj": return "倉"
        case "dayi":                  return "易"
        case "array10":               return "10"
        default:
            return family.chineseName.isEmpty ? "?" : String(family.chineseName.prefix(1))
        }
    }
}

// MARK: - InstallBadge

/// Grey rounded-square tile carrying a family's representative character on the
/// install page — identical styling to the IM-list `IMBadge`. Spec §5.1 / §5.3.
private struct InstallBadge: View {
    let character: String

    var body: some View {
        Text(character)
            .font(.system(size: SettingsMetrics.imBadgeFontSize, weight: .medium))
            .foregroundColor(SettingsTheme.imBadgeForeground)
            .frame(width: SettingsMetrics.imBadgeSize,
                   height: SettingsMetrics.imBadgeSize)
            .background(SettingsTheme.imBadgeBackground,
                        in: RoundedRectangle(cornerRadius: SettingsMetrics.imBadgeCornerRadius))
    }
}
