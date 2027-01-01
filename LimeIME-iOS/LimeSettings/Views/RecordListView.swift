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

// RecordListView.swift
// LimeIME-iOS
//
// Paginated mapping record list with search, add, edit, delete.
// Spec §6.1.

import SwiftUI
#if os(iOS)
import UIKit
#endif

// MARK: - RecordListView

struct RecordListView: View {

    let tableName: String
    let imLabel: String

    @EnvironmentObject private var manageImController: ManageImController
    @EnvironmentObject private var setupController: SetupImController
    @EnvironmentObject private var relayActiveState: RelayActiveState
    @Environment(\.scenePhase) private var scenePhase

    @State private var records: [LimeRecord] = []
    @State private var totalCount: Int = 0
    @State private var page: Int = 0
    @State private var query: String = ""
    @State private var searchByCode: Bool = true
    @State private var statusMessage = ""
    @State private var didPublishEditorClose = false

    @State private var showAdd = false
    @State private var editingRecord: IdentifiableRecord?
    @State private var deleteCandidate: IdentifiableRecord?
    @State private var showDeleteConfirm = false

    // Wrapper to make LimeRecord usable as sheet item
    struct IdentifiableRecord: Identifiable {
        var id: String { record.id }
        let record: LimeRecord
    }

    private let pageSize = 100

    private var totalPages: Int { max(1, (totalCount + pageSize - 1) / pageSize) }
    private var isLastPage: Bool { page >= totalPages - 1 }
    // Amendment A1: mutations require FA confirmed-on + LIME active (relay-resolved).
    // Entry/viewing stays immediate; the capability flips reactively from relay state.
    private var canEdit: Bool { relayActiveState.editingCapability == .live }

    var body: some View {
        VStack(spacing: 0) {
            // Search-mode picker
#if os(macOS)
            LimeSegments(selection: $searchByCode, options: [(true, "字根"), (false, "文字")])
                .padding(.horizontal)
                .padding(.vertical, 6)
#else
            Picker("搜尋模式", selection: $searchByCode) {
                Text("字根").tag(true)
                Text("文字").tag(false)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 6)

            // Inline search field
#endif

            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.secondary)
                TextField("搜尋", text: $query)
                    .autocorrectionDisabled()
#if os(iOS)
                    .textInputAutocapitalization(.never)
#endif
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.secondary)
                    }
#if os(macOS)
                    .buttonStyle(.plain)
#endif
                }
            }
            .padding(8)
            .background(Color(.systemGray6))
            .cornerRadius(10)
            .padding(.horizontal)
            .padding(.bottom, 6)

#if os(macOS)
            // Words can always be edited on a Mac.
            if !statusMessage.isEmpty {
                Label(statusMessage, systemImage: "info.circle").font(.footnote).foregroundColor(.secondary)
            }
#else
            Label(statusMessage.isEmpty ? capabilityMessage : statusMessage,
                  systemImage: capabilityIcon)
                .font(.footnote)
                .foregroundColor(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal)
                .padding(.bottom, 6)
#endif

            List {
                ForEach(records, id: \.id) { record in
                    HStack(spacing: 0) {
                        Text(record.code)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .font(.system(.body, design: .monospaced))
                        Text(record.word)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.body)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        guard canEdit else {
                            statusMessage = unlockHint
                            return
                        }
                        editingRecord = IdentifiableRecord(record: record)
                    }
#if os(macOS)
                    .contextMenu {
                        Button("刪除", role: .destructive) {
                            deleteCandidate = IdentifiableRecord(record: record)
                            showDeleteConfirm = true
                        }
                    }
#endif
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if canEdit {
                            Button(role: .destructive) {
                                deleteCandidate = IdentifiableRecord(record: record)
                                showDeleteConfirm = true
                            } label: {
                                Label("刪除", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .listStyle(.plain)
#if os(macOS)
            .scrollContentBackground(.hidden)
            .padding(.horizontal, 12)
            .environment(\.defaultMinListRowHeight, 48)
#endif

            // Pagination bar
            HStack {
                Button("< 上頁") { changePage(page - 1) }
                    .disabled(page == 0)
                Spacer()
                Text("第 \(page + 1) / \(totalPages) 頁 · \(totalCount) 筆")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
                Button("下頁 >") { changePage(page + 1) }
                    .disabled(isLastPage)
            }
#if os(macOS)
            .buttonStyle(LimeTextButtonStyle())
#endif
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(Color(.systemGroupedBackground))
        }
        .onChange(of: query) { _ in resetAndLoad() }
        .onChange(of: searchByCode) { _ in resetAndLoad() }
#if os(iOS)
        .navigationTitle(imLabel)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    showAdd = true
                } label: {
                    Image(systemName: "plus")
                }
                .disabled(!canEdit)
            }
        }
#else
        .modifier(LimeBarPage(title: imLabel, canAdd: canEdit, add: { showAdd = true }))
#endif
        .onAppear { loadRecords() }
        // Amendment A2: capability just flipped to live — the outbox is drained, so
        // reload to guarantee the editable display is post-flush data.
        .onChange(of: canEdit) { nowEditable in
            if nowEditable {
                statusMessage = ""
                loadRecords()
            }
        }
        .onChange(of: manageImController.refreshToken) { _ in resetAndLoad() }
        .onChange(of: scenePhase) { _ in
            if scenePhase == .background {
                publishEditorCloseIfNeeded()
            }
        }
        .onDisappear { publishEditorCloseIfNeeded() }
        .sheet(isPresented: $showAdd, onDismiss: { loadRecords() }) {
            AddRecordView(tableName: tableName)
        }
        .sheet(item: $editingRecord, onDismiss: { loadRecords() }) { wrapper in
            EditRecordView(tableName: tableName, record: wrapper.record)
        }
        .alert("確認刪除", isPresented: $showDeleteConfirm, presenting: deleteCandidate) { wrapper in
            Button("刪除", role: .destructive) {
                deleteRecord(wrapper.record)
            }
            Button("取消", role: .cancel) {}
        } message: { wrapper in
            Text("確定要刪除「\(wrapper.record.word)」(\(wrapper.record.code))？")
        }
    }

    // MARK: - Data

    /// Full reload: fetches records + count. Use on appear, query change, and after mutations.
    private func loadRecords() {
        Task {
            let result = await manageImController.loadRecords(
                table: tableName, query: query.isEmpty ? nil : query,
                searchByCode: searchByCode, page: page)
            records = result.records
            totalCount = result.total
        }
    }

    /// Page-only reload: fetches records without re-running COUNT. Use for page navigation.
    private func loadPage() {
        Task {
            records = await manageImController.loadPage(
                table: tableName, query: query.isEmpty ? nil : query,
                searchByCode: searchByCode, page: page)
        }
    }

    private func resetAndLoad() {
        page = 0
        loadRecords()   // query changed — need fresh count
    }

    private func changePage(_ newPage: Int) {
        guard newPage >= 0, newPage < totalPages else { return }
        page = newPage
        loadPage()      // total already known — skip COUNT
    }

    private func deleteRecord(_ record: LimeRecord) {
        guard canEdit else { return }
        statusMessage = ""
        Task {
            if case .failure(let error) = await manageImController.deleteRecord(table: tableName, id: record.id, old: record) {
                statusMessage = error.localizedDescription
            }
            loadRecords()   // count changed — full reload
        }
    }

    // Amendment A2: while the keyboard is active + FA but its outbox hasn't proven
    // drained, editing stays locked with a syncing message instead of the unlock hint.
    private var unlockHint: String {
        relayActiveState.isSyncPending
            ? "鍵盤資料同步中，完成後即可編輯…"
            : "開啟完整取用並將鍵盤切換至萊姆輸入法以編輯字根資料"
    }

    private var capabilityMessage: String {
        canEdit ? "即時資料可編輯；鍵盤會在離開後套用變更。" : unlockHint
    }

    private var capabilityIcon: String {
        if canEdit { return "checkmark.circle" }
        return relayActiveState.isSyncPending ? "arrow.triangle.2.circlepath" : "lock"
    }

    private func publishEditorCloseIfNeeded() {
        guard !didPublishEditorClose else { return }
        didPublishEditorClose = true
        Task {
            _ = await setupController.publishEditorChanges(stem: tableName)
        }
    }
}
